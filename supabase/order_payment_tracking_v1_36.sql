-- =====================================================================================================
-- order_payment_tracking_v1_36.sql (v1.36) - payment buttons on the Order Board.
-- RUN ORDER: after offline_payments.sql, order_pay_requests.sql, tables_tabs_v1_33.sql (needs order_payments, _offpay_refresh,
--   _rt_add, _audit, vendor_perm, vendor_tabs). Idempotent. No table is changed. No DELETE. Every UPDATE has a WHERE.
-- What the board does with it:
--   * MARK PAID uses the existing vendor_record_payment(order, 'full', null, method, note) (v1.13, 'orders_update' = owner, sub-admin,
--     staff). It writes one append-only order_payments row (who = recorded_by, when = created_at, method) and refreshes
--     orders.offline_status / amount_paid_xcd. Tracking only: no wallet, no card, no money moves. Orders already paid online (card)
--     or by the old test wallet have orders.payment_status = 'paid'; vendor_record_payment refuses them, so nothing is double counted.
--   * vendor_board_payments(vendor, orders[]) - read the live (not voided) payment rows of some orders with the name of who recorded
--     each one and whether the caller may undo it.
--   * vendor_board_undo_payment(order) - UNDO: voids the cash / card / bank / other rows of one order so it is Unpaid again.
--       - Owner and sub-admins ('refunds'): any time. Staff ('orders_update'): only rows recorded in the last 15 minutes.
--       - Never touches wallet / online card / gift card rows (money really moved there; those are refunded, not undone).
--       - Refused once the table tab of a dine-in ticket is closed (the closed tab keeps the totals it was closed with).
--       - The record is kept, marked void with the reason 'Undone from the Order Board' (who and when). Audit log entry. The customer
--         (if the order has one) gets the same "payment record corrected" bell as a dashboard void.
--   * RLS / grants: no table is opened to clients. Both functions are SECURITY DEFINER, check vendor_perm on the order's own shop,
--     and are granted to authenticated only (anon cannot call them).
-- =====================================================================================================

create or replace function public.vendor_board_payments(p_vendor uuid, p_orders uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare can_upd boolean; can_ref boolean; ids uuid[] := coalesce(p_orders, '{}'::uuid[]);
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if not public.vendor_perm(p_vendor, 'orders_view') then raise exception 'You do not have access to this business'; end if;
  if cardinality(ids) > 300 then raise exception 'Too many orders at once'; end if;
  can_upd := public.vendor_perm(p_vendor, 'orders_update');
  can_ref := public.vendor_perm(p_vendor, 'refunds');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', p.id, 'order_id', p.order_id, 'amount_xcd', p.amount_xcd, 'kind', p.kind, 'method', p.method,
             'note', p.note, 'created_at', p.created_at,
             'by_name', coalesce(nullif(btrim(pr.full_name), ''), 'Team member'),
             'can_undo', (can_upd and p.method in ('cash','card','bank','other')
                          and not exists (select 1 from public.vendor_tabs t where t.id = o.tab_id and t.status = 'closed')
                          and (can_ref or p.created_at > now() - interval '15 minutes'))
           ) order by p.created_at)
      from public.order_payments p
      join public.orders o on o.id = p.order_id
      left join public.profiles pr on pr.id = p.recorded_by
     where o.vendor_id = p_vendor and p.vendor_id = p_vendor and p.order_id = any(ids) and not p.voided), '[]'::jsonb);
end $$;

create or replace function public.vendor_board_undo_payment(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid := auth.uid(); o record; n int := 0; amt numeric := 0; ms text[]; res jsonb; can_ref boolean; tab_closed boolean; stale int;
begin
  if uid is null then raise exception 'Please sign in'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or not public.vendor_perm(o.vendor_id, 'orders_update') then raise exception 'Order not found'; end if;
  can_ref := public.vendor_perm(o.vendor_id, 'refunds');
  select exists (select 1 from public.vendor_tabs t where t.id = o.tab_id and t.status = 'closed') into tab_closed;
  select count(*), coalesce(sum(amount_xcd), 0), array_agg(distinct method),
         count(*) filter (where created_at <= now() - interval '15 minutes')
    into n, amt, ms, stale
    from public.order_payments where order_id = o.id and not voided and method in ('cash','card','bank','other');
  if n = 0 then
    if o.payment_status = 'paid' or coalesce(o.amount_paid_xcd, 0) > 0 then
      raise exception 'This payment was made online (card or wallet), so it cannot be undone here. Refunds are done from the order card in your dashboard.';
    end if;
    return jsonb_build_object('ok', true, 'repeat', true, 'order_id', o.id, 'offline_status', o.offline_status, 'amount_paid_xcd', coalesce(o.amount_paid_xcd, 0));
  end if;
  if tab_closed then raise exception 'This table tab is closed, so its payments are locked.'; end if;
  if not can_ref and stale > 0 then raise exception 'Staff can undo a payment for 15 minutes after recording it. Ask the owner or a sub-admin.'; end if;
  update public.order_payments set voided = true, void_reason = 'Undone from the Order Board', voided_by = uid, voided_at = now()
   where order_id = o.id and not voided and method in ('cash','card','bank','other');
  res := public._offpay_refresh(o.id);
  perform public._audit(o.vendor_id, 'order_payment_undone', o.consumer_id,
    jsonb_build_object('order_id', o.id, 'order_number', o.order_number, 'voided_xcd', amt, 'rows', n, 'methods', to_jsonb(ms)));
  begin
    perform public._rt_add(o.consumer_id, 'payment_voided', 'Order ' || o.order_number || ': payment record corrected',
      public._rt_money(amt) || ' payment was voided. Balance due ' || public._rt_money((res->>'balance_due_xcd')::numeric) || '.',
      'dashboard-consumer.html?order=' || o.id::text, 'order', o.id, o.vendor_id, false);
  exception when undefined_function then null; end;
  return res || jsonb_build_object('ok', true, 'voided_rows', n, 'voided_xcd', amt);
end $$;

revoke all on function public.vendor_board_payments(uuid, uuid[]), public.vendor_board_undo_payment(uuid) from public, anon;
grant execute on function public.vendor_board_payments(uuid, uuid[]), public.vendor_board_undo_payment(uuid) to authenticated;

notify pgrst, 'reload schema';

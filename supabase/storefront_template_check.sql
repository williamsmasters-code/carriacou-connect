-- =====================================================================================================
-- Carriacou Connect v1.27.1: tighten the shared template check so it is never unknown.
-- Run AFTER storefront_restaurant.sql (order: ... storefronts.sql, storefront_looks.sql,
--   storefront_restaurant.sql, storefront_template_check.sql). Safe to run more than once.
-- Re-run dependencies: this file redefines _shop_has_template (last set by storefronts.sql).
--   If storefronts.sql is ever run again, run this file again after it.
-- Payments stay in mock mode: nothing here charges a card.
-- =====================================================================================================
-- Why: _shop_has_template used "primary template = this key or an extra storefront has it".
-- When a shop has no layout row (or no live primary template), "NULL = 'pizzeria'" is unknown
-- in SQL, and "unknown or false" is unknown. Callers such as "if not _shop_has_template then
-- refuse" do not enter the refuse branch when the answer is unknown, so a standard shop could
-- be treated as if it had the template (Pizza Builder setup; Restaurant tools and catering
-- before the v1.27 coalesce). No template, or unknown, now means a standard shop: no template
-- tools, menus, or template-only order rules.
-- _template_live and _template_live_primary already return NULL for a standard shop; their
-- callers already use "is null" / "is not null" / "is distinct from", which are safe.
-- =====================================================================================================

create or replace function public._shop_has_template(p_vendor uuid, p_key text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public._template_live_primary(p_vendor) = p_key, false)
      or exists (select 1 from public.storefronts s
                   where s.vendor_id = p_vendor and not s.is_primary and s.template_key = p_key
                     and public._sf_active(s));
$$;
revoke all on function public._shop_has_template(uuid, text) from public, anon, authenticated;

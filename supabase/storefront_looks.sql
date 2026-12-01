-- =====================================================================================================
-- v1.26 Storefront look (Phase D of the Multiple Storefronts Plan v2): themes and layouts per storefront.
-- Run AFTER storefronts.sql (v1.25). Safe to run more than once. If storefronts.sql is ever run again,
-- run this file again afterwards (it extends public._sf_json with the "look").
--
-- Daniel's rules: themes and layouts only. There is NO vendor HTML or CSS anywhere. A look is a handful of
-- keys from fixed lists (theme, fonts, layout), two optional colours that must be #rrggbb hex, a banner
-- on/off switch, optional https photo links and tagline (as in v1.22), and an order for the menu sections.
-- The site turns these into CSS classes and CSS variables itself; nothing the vendor types becomes code.
--
-- Contrast (Daniel wants high contrast): for any theme other than Classic the database itself refuses a look
-- unless   text on the background   >= 7:1  (WCAG AAA),
--          button text on the accent >= 4.5:1 (WCAG AA), and
--          the accent on the background >= 3:1 (so headings, borders and chips stand out).
-- The text and button-text colours are not chosen by the vendor: the site uses near-black (#111111) or white,
-- whichever is clearer on that colour.
--
-- No row = "Classic": the storefront looks exactly as it did in v1.25 (the shop's own template settings).
-- Available on every plan (section 5 of the plan: "all tiers that have a storefront editor").
-- Only the shop owner can change a look (same as the v1.22 template look settings); the team can read it.
-- =====================================================================================================

create table if not exists public.storefront_looks (
  storefront_id uuid primary key references public.storefronts(id) on delete cascade,
  theme         text not null default 'classic',
  accent        text,
  background    text,
  heading_font  text not null default 'site',
  body_font     text not null default 'site',
  layout        text not null default 'auto',
  show_banner   boolean not null default true,
  tagline       text,
  banner_url    text,
  logo_url      text,
  section_order uuid[] not null default '{}',
  updated_at    timestamptz not null default now(),
  updated_by    uuid
);
do $$ begin
  alter table public.storefront_looks drop constraint if exists storefront_looks_theme_ck;
  alter table public.storefront_looks add constraint storefront_looks_theme_ck check (theme in ('classic','ocean','lagoon','sunset','spice','forest','sand','midnight','mono','custom'));
  alter table public.storefront_looks drop constraint if exists storefront_looks_hex_ck;
  alter table public.storefront_looks add constraint storefront_looks_hex_ck check ((accent is null or accent ~ '^#[0-9a-f]{6}$') and (background is null or background ~ '^#[0-9a-f]{6}$'));
  alter table public.storefront_looks drop constraint if exists storefront_looks_font_ck;
  alter table public.storefront_looks add constraint storefront_looks_font_ck check (heading_font in ('site','sans','serif','rounded','elegant','mono') and body_font in ('site','sans','serif','rounded','elegant','mono'));
  alter table public.storefront_looks drop constraint if exists storefront_looks_layout_ck;
  alter table public.storefront_looks add constraint storefront_looks_layout_ck check (layout in ('auto','grid','list','feature','compact'));
  alter table public.storefront_looks drop constraint if exists storefront_looks_text_ck;
  alter table public.storefront_looks add constraint storefront_looks_text_ck check (char_length(coalesce(tagline,'')) <= 120
    and (banner_url is null or (banner_url ~ '^https://[^\s<>"''()\\]+$' and char_length(banner_url) <= 500))
    and (logo_url is null or (logo_url ~ '^https://[^\s<>"''()\\]+$' and char_length(logo_url) <= 500))
    and coalesce(array_length(section_order, 1), 0) <= 40);
end $$;

alter table public.storefront_looks enable row level security;
drop policy if exists storefront_looks_team_read on public.storefront_looks;
create policy storefront_looks_team_read on public.storefront_looks for select to authenticated
  using (exists (select 1 from public.storefronts s where s.id = storefront_id and (public.vendor_role(s.vendor_id) is not null or public.is_admin())));
revoke insert, update, delete on public.storefront_looks from anon, authenticated;
grant select on public.storefront_looks to authenticated;

-- ---------- colour helpers (WCAG 2 relative luminance and contrast ratio) ----------
create or replace function public._lk_lin(c numeric) returns numeric
language sql immutable as $$ select case when c <= 0.03928 then c / 12.92 else power((c + 0.055) / 1.055, 2.4) end $$;
create or replace function public._lk_lum(h text) returns numeric
language sql immutable set search_path = public, pg_temp as $$
  select 0.2126 * public._lk_lin(('x' || substr(h, 2, 2))::bit(8)::int / 255.0)
       + 0.7152 * public._lk_lin(('x' || substr(h, 4, 2))::bit(8)::int / 255.0)
       + 0.0722 * public._lk_lin(('x' || substr(h, 6, 2))::bit(8)::int / 255.0);
$$;
create or replace function public._lk_ratio(a text, b text) returns numeric
language sql immutable set search_path = public, pg_temp as $$
  select round((greatest(public._lk_lum(a), public._lk_lum(b)) + 0.05) / (least(public._lk_lum(a), public._lk_lum(b)) + 0.05), 2);
$$;
-- the text colour the site puts on a colour: near-black or white, whichever is clearer
create or replace function public._lk_on(h text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case when public._lk_ratio('#111111', h) >= public._lk_ratio('#ffffff', h) then '#111111' else '#ffffff' end;
$$;
-- preset themes: accent and background (the same list is in look.js)
create or replace function public._lk_theme(k text, out accent text, out background text)
language sql immutable as $$
  select x.a, x.b from (values
    ('ocean',   '#075985', '#f0f9ff'), ('lagoon', '#0e7490', '#ecfeff'), ('sunset', '#9a3412', '#fff7ed'),
    ('spice',   '#991b1b', '#fef2f2'), ('forest', '#166534', '#f0fdf4'), ('sand',   '#854d0e', '#fefce8'),
    ('midnight','#fbbf24', '#0f172a'), ('mono',   '#000000', '#ffffff')) x(k, a, b) where x.k = $1;
$$;
-- the contrast report for an accent and background (used by the save check and returned to the editor)
create or replace function public.look_contrast(p_accent text, p_background text) returns jsonb
language plpgsql immutable set search_path = public, pg_temp as $$
declare a text := lower(btrim(coalesce(p_accent, ''))); b text := lower(btrim(coalesce(p_background, ''))); t numeric; bt numeric; ab numeric;
begin
  if a !~ '^#[0-9a-f]{6}$' or b !~ '^#[0-9a-f]{6}$' then return jsonb_build_object('ok', false, 'error', 'Colours must look like #1a7f8e'); end if;
  t := public._lk_ratio(public._lk_on(b), b); bt := public._lk_ratio(public._lk_on(a), a); ab := public._lk_ratio(a, b);
  return jsonb_build_object('ok', t >= 7 and bt >= 4.5 and ab >= 3, 'text', t, 'button', bt, 'accent', ab,
    'text_color', public._lk_on(b), 'button_text', public._lk_on(a), 'need', jsonb_build_object('text', 7, 'button', 4.5, 'accent', 3));
end $$;
grant execute on function public.look_contrast(text, text) to anon, authenticated;

-- ---------- the look as JSON (null = Classic) ----------
create or replace function public._sf_look_json(p_storefront uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('theme', l.theme, 'accent', coalesce(l.accent, t.accent), 'background', coalesce(l.background, t.background),
    'custom_accent', l.accent, 'custom_background', l.background,
    'heading_font', l.heading_font, 'body_font', l.body_font, 'layout', l.layout, 'show_banner', l.show_banner,
    'tagline', l.tagline, 'banner_url', l.banner_url, 'logo_url', l.logo_url, 'section_order', to_jsonb(l.section_order), 'updated_at', l.updated_at)
  from public.storefront_looks l left join lateral public._lk_theme(l.theme) t on true where l.storefront_id = p_storefront;
$$;
revoke all on function public._sf_look_json(uuid) from public, anon, authenticated;

-- _sf_json (storefronts.sql) + "look": every storefront list and page now carries its own look
create or replace function public._sf_json(s public.storefronts, p_full boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', s.id, 'vendor_id', s.vendor_id, 'name', s.name, 'slug', s.slug, 'is_primary', s.is_primary,
    'template_key', case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end,
    'template_label', case when (case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end) is null then 'Standard shop page'
                           else public._template_label(case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end) end,
    'location_name', s.location_name, 'address', s.address, 'phone', s.phone, 'pickup_note', s.pickup_note,
    'status', s.status, 'active', public._sf_active(s), 'grace_until', s.grace_until, 'position', s.position,
    'all_products', s.all_products, 'own_stock', s.own_stock,
    'product_ids', case when s.all_products then null else coalesce((select jsonb_agg(sp.product_id) from public.storefront_products sp where sp.storefront_id = s.id), '[]'::jsonb) end,
    'look', public._sf_look_json(s.id))
  || case when p_full then jsonb_build_object('request_note', s.request_note, 'quote', s.quote, 'fee_billed_cents', s.fee_billed_cents, 'fee_waived', s.fee_waived,
    'admin_note', s.admin_note, 'deny_reason', s.deny_reason, 'cancel_reason', s.cancel_reason, 'created_at', s.created_at, 'decided_at', s.decided_at, 'live_at', s.live_at,
    'stock', case when s.own_stock then coalesce((select jsonb_object_agg(ss.product_id, ss.qty) from public.storefront_stock ss where ss.storefront_id = s.id), '{}'::jsonb) end,
    'bill', (select jsonb_build_object('id', b.id, 'status', b.status, 'total_cents', b.total_cents, 'invoice_cents', b.invoice_cents,
                                       'from_funds_cents', b.from_funds_cents, 'paid_at', b.paid_at) from public.vendor_bills b where b.id = s.fee_bill_id))
  else '{}'::jsonb end;
$$;
revoke all on function public._sf_json(public.storefronts, boolean) from public, anon, authenticated;

-- ---------- owner: save / reset a storefront's look ----------
create or replace function public.storefront_look_save(p_storefront uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; th text; ac text; bg text; hf text; bf text; ly text; sb boolean; tg text; bn text; lg text;
        so uuid[] := '{}'; x jsonb; e text; ct jsonb;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'vendor_edit') then raise exception 'LOOK: Only the shop owner can change a storefront''s look'; end if;
  if s.status in ('denied','cancelled') then raise exception 'LOOK: This storefront request is closed'; end if;
  p := coalesce(p, '{}'::jsonb);
  if jsonb_typeof(p) <> 'object' then raise exception 'LOOK: The look must be a set of choices'; end if;
  th := lower(btrim(coalesce(p->>'theme', 'classic')));
  if th not in ('classic','ocean','lagoon','sunset','spice','forest','sand','midnight','mono','custom') then raise exception 'LOOK: Pick one of the colour themes'; end if;
  ac := nullif(lower(btrim(coalesce(p->>'accent', ''))), ''); bg := nullif(lower(btrim(coalesce(p->>'background', ''))), '');
  if (ac is not null and ac !~ '^#[0-9a-f]{6}$') or (bg is not null and bg !~ '^#[0-9a-f]{6}$') then raise exception 'LOOK: Colours must look like #1a7f8e (a # and six of 0-9 or a-f)'; end if;
  if th = 'custom' then
    if ac is null or bg is null then raise exception 'LOOK: A custom theme needs an accent colour and a background colour'; end if;
  else ac := null; bg := null; end if;
  if th <> 'classic' then
    ct := public.look_contrast(coalesce(ac, (public._lk_theme(th)).accent), coalesce(bg, (public._lk_theme(th)).background));
    if (ct->>'text')::numeric < 7 then raise exception 'LOOK_CONTRAST: Text would be hard to read on this background (contrast %:1, needs at least 7:1). Pick a lighter or darker background.', ct->>'text'; end if;
    if (ct->>'button')::numeric < 4.5 then raise exception 'LOOK_CONTRAST: Button text would be hard to read on this accent colour (contrast %:1, needs at least 4.5:1). Pick a lighter or darker accent.', ct->>'button'; end if;
    if (ct->>'accent')::numeric < 3 then raise exception 'LOOK_CONTRAST: The accent colour does not stand out from the background (contrast %:1, needs at least 3:1).', ct->>'accent'; end if;
  end if;
  hf := lower(btrim(coalesce(p->>'heading_font', 'site'))); bf := lower(btrim(coalesce(p->>'body_font', 'site')));
  if hf not in ('site','sans','serif','rounded','elegant','mono') or bf not in ('site','sans','serif','rounded','elegant','mono') then raise exception 'LOOK: Pick a font from the list'; end if;
  ly := lower(btrim(coalesce(p->>'layout', 'auto')));
  if ly not in ('auto','grid','list','feature','compact') then raise exception 'LOOK: Pick a layout from the list'; end if;
  sb := coalesce((p->>'show_banner')::boolean, true);
  tg := nullif(btrim(coalesce(p->>'tagline', '')), ''); bn := nullif(btrim(coalesce(p->>'banner_url', '')), ''); lg := nullif(btrim(coalesce(p->>'logo_url', '')), '');
  if char_length(coalesce(tg, '')) > 120 then raise exception 'LOOK: Keep the tagline under 120 characters'; end if;
  if tg ~ '[<>]' then raise exception 'LOOK: The tagline cannot contain < or >'; end if;
  if bn is not null and (bn !~ '^https://[^\s<>"''()\\]+$' or char_length(bn) > 500) then raise exception 'LOOK: The banner photo must be an https:// link'; end if;
  if lg is not null and (lg !~ '^https://[^\s<>"''()\\]+$' or char_length(lg) > 500) then raise exception 'LOOK: The logo must be an https:// link'; end if;
  if p ? 'section_order' and jsonb_typeof(p->'section_order') = 'array' then
    if jsonb_array_length(p->'section_order') > 40 then raise exception 'LOOK: Too many sections'; end if;
    for x in select * from jsonb_array_elements(p->'section_order') loop
      e := x #>> '{}';
      if e !~ '^[0-9a-f-]{36}$' or not exists (select 1 from public.shop_sections ss where ss.id = e::uuid and ss.vendor_id = s.vendor_id) then
        raise exception 'LOOK: The section order lists a section that is not in this shop'; end if;
      if not e::uuid = any(so) then so := so || e::uuid; end if;
    end loop;
  elsif p ? 'section_order' and jsonb_typeof(p->'section_order') not in ('array','null') then raise exception 'LOOK: The section order must be a list';
  end if;
  insert into public.storefront_looks as l (storefront_id, theme, accent, background, heading_font, body_font, layout, show_banner, tagline, banner_url, logo_url, section_order, updated_at, updated_by)
    values (s.id, th, ac, bg, hf, bf, ly, sb, tg, bn, lg, so, now(), auth.uid())
  on conflict (storefront_id) do update set theme = excluded.theme, accent = excluded.accent, background = excluded.background,
    heading_font = excluded.heading_font, body_font = excluded.body_font, layout = excluded.layout, show_banner = excluded.show_banner,
    tagline = excluded.tagline, banner_url = excluded.banner_url, logo_url = excluded.logo_url, section_order = excluded.section_order,
    updated_at = now(), updated_by = auth.uid();
  perform public._audit(s.vendor_id, 'storefront_look_saved', null, jsonb_build_object('storefront', s.id, 'theme', th, 'layout', ly));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_look_save(uuid, jsonb) from public, anon;
grant execute on function public.storefront_look_save(uuid, jsonb) to authenticated;

create or replace function public.storefront_look_reset(p_storefront uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'vendor_edit') then raise exception 'LOOK: Only the shop owner can change a storefront''s look'; end if;
  delete from public.storefront_looks where storefront_id = s.id;
  perform public._audit(s.vendor_id, 'storefront_look_reset', null, jsonb_build_object('storefront', s.id));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_look_reset(uuid) from public, anon;
grant execute on function public.storefront_look_reset(uuid) to authenticated;

-- the colour helpers (_lk_*) are plain maths and stay callable: the editor's contrast check and look_contrast use them.

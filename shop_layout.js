// v1.17 shop layout switch. v1.26: the storefront look (look.js) is applied on top of templates; custom layouts ignore it. v1.25: extra storefronts (ctx.storefront) use their own page type; custom layouts stay on the main storefront. v1.22: a third kind, TEMPLATE (storefront.js), between default and custom.
// Public: CC.shopLayout.render(el, ctx, renderDefault) — if the shop is set to a CUSTOM layout, loads
//   /custom/<slug>/layout.css (optional) and /custom/<slug>/layout.js, then calls the layout's render(el, ctx).
//   Any problem (no SQL yet, missing file, script error, timeout, render throws) falls back to the default layout.
//   v1.22: if the shop has a live storefront TEMPLATE, draws it with CC.storefront (storefront.js); any problem falls back to the default.
//   The shop team can preview with vendor.html?id=<shop>&sfpreview=1 (saved template) or &sfpreview=<template key> (locked preview).
// Admin: CC.shopLayout.adminMount(el, sb, vendor) — default/custom switch (database only lets admins change it).
(function(){
const C=window.CC||(window.CC={});const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const SLUG=/^[a-z0-9][a-z0-9-]{0,47}$/;
const REG=window.CC_LAYOUTS=window.CC_LAYOUTS||{};
// a custom layout.js calls CC.registerLayout('<slug>', {render(el, ctx){...}})
C.registerLayout=(slug,def)=>{REG[slug]=def};
const loadScript=(src,ms)=>new Promise((res,rej)=>{const s=document.createElement('script');s.src=src;s.async=true;let done=false;
 const t=setTimeout(()=>{if(!done){done=true;rej(new Error('timeout'))}},ms);
 s.onload=()=>{if(!done){done=true;clearTimeout(t);res()}};s.onerror=()=>{if(!done){done=true;clearTimeout(t);rej(new Error('missing '+src))}};document.head.appendChild(s)});
async function getLayout(vendorId){
 try{if(!C.configured)return {mode:'default'};const sb=await C.client();if(!sb)return {mode:'default'};
  const r=await sb.rpc('shop_layout',{p_vendor:vendorId});if(r.error||!r.data)return {mode:'default'};return r.data}catch(e){return {mode:'default'}}}
const TKEY=/^(pizzeria|restaurant|auto_parts|building_supplies|food_store)$/;
async function renderTemplate(el,ctx,renderDefault,L,pre){
 try{
  if(!C.storefront)throw new Error('storefront.js is not loaded');
  const pv=pre?'':(new URLSearchParams(location.search).get('sfpreview')||'').toLowerCase();
  const info=pre||await C.storefront.load(await C.client(),ctx.shop.id,!!pv);
  let key=info&&info.template,note='';
  if(pv&&info&&info.preview){
   if(TKEY.test(pv))key=pv;
   if(key)note='<b>Preview</b> of the '+(C.storefront.TEMPLATES[key]||{}).label+' template with your products. '+(info.live&&key===info.template?'This is what shoppers see.':'Shoppers do not see this yet.');
  }
  if(!key||!TKEY.test(key))throw new Error('no live template');
  el.innerHTML='';el.classList.add('template-layout','tl-'+key);document.body.classList.add('has-template-layout');
  // v1.26: the storefront's own look (look.js) goes on top: tagline/banner/logo/section order first, then colours, fonts and item layout.
  const LK=ctx.storefront&&ctx.storefront.look||null,LO=C.look&&LK?C.look:null;
  C.storefront.render(el,ctx,LO?LO.adjustInfo(info,LK):info,{template:key,previewNote:note,photos:LO?LO.photos(LK):false});
  if(C.look)C.look.apply(el,LK,{kind:'template'});
  return {mode:'template',template:key}
 }catch(e){
  if(L)console.warn('Storefront template failed, using the default layout:',e&&e.message||e);
  if(C.look)C.look.clear(el);el.classList.remove('template-layout');document.body.classList.remove('has-template-layout');el.innerHTML='';
  renderDefault();if(L)window.__layoutFallback=(window.__layoutFallback||0)+1;return {mode:'default',fallback:!!L,error:String(e&&e.message||e)}}
}
async function render(el,ctx,renderDefault){
 // v1.25: an extra storefront (vendor.html?s=…) draws its own page type: a template (data from storefront_public) or the standard page.
 const SF=ctx.storefront;
 if(SF&&!SF.is_primary){if(SF.template&&SF.info&&TKEY.test(SF.template))return renderTemplate(el,ctx,renderDefault,{mode:'template'},SF.info);renderDefault();return {mode:'default'}}
 const L=await getLayout(ctx.shop.id);
 if(L.mode==='template')return renderTemplate(el,ctx,renderDefault,L);
 if(L.mode!=='custom'&&new URLSearchParams(location.search).get('sfpreview')&&C.configured)return renderTemplate(el,ctx,renderDefault,null);
 if(L.mode!=='custom'||!SLUG.test(L.slug||'')){renderDefault();return {mode:'default'}}
 const base='custom/'+L.slug+'/';let css=null;
 try{
  css=document.createElement('link');css.rel='stylesheet';css.href=base+'layout.css';css.dataset.customLayout=L.slug;
  css.onerror=()=>{css&&css.remove()};document.head.appendChild(css);   // css is optional
  if(!REG[L.slug])await loadScript(base+'layout.js',6000);
  const def=REG[L.slug];if(!def||typeof def.render!=='function')throw new Error('layout.js did not call CC.registerLayout("'+L.slug+'", …)');
  if(C.look)C.look.clear(el);el.innerHTML='';el.classList.add('custom-layout','cl-'+L.slug);   // v1.26: bespoke layouts ignore the storefront lookdocument.body.classList.add('has-custom-layout');
  await def.render(el,Object.assign({slug:L.slug,renderDefault},ctx));
  return {mode:'custom',slug:L.slug}
 }catch(e){
  console.warn('Custom layout "'+L.slug+'" failed, using the default layout:',e&&e.message||e);
  if(css)css.remove();el.classList.remove('custom-layout','cl-'+L.slug);document.body.classList.remove('has-custom-layout');el.innerHTML='';
  renderDefault();window.__layoutFallback=(window.__layoutFallback||0)+1;return {mode:'default',fallback:true,error:String(e&&e.message||e)}}
}
async function adminMount(el,sb,v){
 const draw=async(note,ok)=>{
  const r=await sb.rpc('shop_layout',{p_vendor:v.id});
  if(r.error){el.innerHTML='<h3>Shop layout</h3><p class="muted">Not switched on yet: run supabase/shop_layouts.sql in Supabase.</p>';return}
  const L=r.data||{mode:'default'};
  const tl=L.mode==='template'?`<div class="notice ok">This shop shows the <b>${esc((C.storefront&&C.storefront.TEMPLATES[L.template]||{}).label||L.template)}</b> storefront template${L.grace_until?' (grace period until '+esc(new Date(L.grace_until).toLocaleDateString('en-US',{timeZone:'America/Grenada',day:'numeric',month:'short',year:'numeric'}))+' AST)':''}. Templates are managed on the <a href="admin.html#templates">Template requests</a> tab. Choosing a custom layout here pauses the template; choosing default switches it off.</div>`:'<p class="muted"><small>Storefront templates (Pizzeria, Restaurant and others) are requested by the shop and approved on the <a href="admin.html#templates">Template requests</a> tab.</small></p>';
  el.innerHTML=`<h3>Shop layout</h3>${tl}${note?`<div class="notice ${ok?'ok':'err'}" role="status">${esc(note)}</div>`:''}
  <p class="muted">Every shop uses the <b>default</b> layout. A <b>custom</b> layout is a bespoke design built by Carriacou Connect (paid service) and served from <code>/custom/&lt;key&gt;/layout.js</code>. If the custom file is missing or breaks, shoppers automatically see the default layout.</p>
  <form id="vl-f" novalidate><fieldset class="vl-mode"><legend>Layout</legend>
   <label class="chk"><input type="radio" name="vl-m" value="default"${L.mode==='default'?' checked':''}> <span>Default layout</span></label>
   <label class="chk"><input type="radio" name="vl-m" value="custom"${L.mode==='custom'?' checked':''}> <span>Custom layout</span></label></fieldset>
   <label>Custom layout key (folder under /custom/)<input id="vl-slug" maxlength="48" placeholder="e.g. pizza-palace" value="${esc(L.slug||'')}" autocomplete="off" spellcheck="false"></label>
   <label>Note (optional)<input id="vl-note" maxlength="300" placeholder="e.g. Iteration 2 approved by owner"></label>
   <p class="vl-acts"><button class="btn" type="submit">Save layout</button> <a class="btn ghost" href="vendor.html?id=${encodeURIComponent(v.id)}" target="_blank" rel="noopener">View shop page</a> <a class="btn ghost" href="admin.html#exits" id="vl-charge">Log a setup / design charge →</a></p>
   <p class="muted"><small>Charging for a custom layout is manual: use “Charge a platform service” (Setup / photo service) on the Funds &amp; exits tab. Nothing is charged automatically.</small></p></form>`;
  el.querySelector('#vl-f').onsubmit=async e=>{e.preventDefault();const m=el.querySelector('[name=vl-m]:checked').value,s=el.querySelector('#vl-slug').value.trim().toLowerCase();
   if(m==='custom'&&!SLUG.test(s))return draw('Enter a layout key: lowercase letters, numbers and dashes (it must match the folder name).',false);
   const x=await sb.rpc('admin_set_vendor_layout',{p_vendor:v.id,p_mode:m,p_slug:s||null,p_note:el.querySelector('#vl-note').value.trim()||null});
   if(x.error)return draw(x.error.message,false);await draw(m==='custom'?'Custom layout "'+s+'" switched on for '+v.name+'.':'Default layout switched on for '+v.name+'.',true)};
 };
 await draw();
}
C.shopLayout={render,adminMount,getLayout};
})();

// v1.22 Studio "Storefront" tab (Storefront templates, Phase 1).
// Owner: request a template (or a change), cancel a waiting request, pay an invoiced fee from CC Cash, and set up the template:
//   banner, logo, tagline, accent colour, ready time and busy mode, orders while closed, opening hours and special dates.
// Owner and sub-admins: shop sections and which products go in them. v1.23: the Item options panel (options_studio.js) sits below. Lite / Standard: locked preview with an upgrade link.
// All rules are enforced in supabase/storefront_templates.sql; this screen only shows them.
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const TZ='America/Grenada';
const money=c=>c==null?'':'EC$'+(Number(c)/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'})+' AST':'';
const dOnly=d=>d?new Date(d).toLocaleDateString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric'}):'';
const fixErr=m=>String(m||'Something went wrong. Try again.').replace(/^CC_CASH_LOW:\s*/,'');
const notOn=m=>/Could not find the function|schema cache|does not exist/i.test(m||'');
const DAYS=['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
const T=()=>(C.storefront&&C.storefront.TEMPLATES)||{};
const priceLine=q=>{
 if(!q.eligible)return 'For Plus+, Pro and Enterprise';
 if(q.included)return 'Included with Enterprise (no fee)';
 if(q.kind==='restore')return 'Free: this template is already yours';
 if(!q.fee_set)return (q.kind==='change'?'Change fee':'Setup fee')+' not set yet. Carriacou Connect confirms the price when it approves.';
 return (q.kind==='change'?'Change fee ':'One-off setup fee ')+money(q.amount_cents)+(q.pro_discount_pct>0&&q.full_cents?' ('+money(q.full_cents)+' less your '+(+q.pro_discount_pct)+'% Pro discount)':'')+', paid from CC Cash';
};
const STATE={pending:['Waiting for approval','wait'],waiting_payment:['Approved: payment needed','pay'],live:['Approved','ok'],denied:['Denied','no'],cancelled:['Cancelled','off']};
async function mount(el,o){
 const {sb,vendor}=o;const canSec=!!(o.can&&o.can('products_edit'));
 let st=null,info=null,prods=null,msg=null,hours=null,exc=null,secs=null,optsEl=null,pzEl=null,pzKey=null,rsEl=null,fsEl=null, bsEl=null, auEl=null;
 const say=(t,ok)=>{msg={t,ok}};
 const load=async()=>{
  const r=await sb.rpc('my_template_requests',{p_vendor:vendor.id});
  if(r.error){st=null;el.innerHTML=notOn(r.error.message)?'<h3>Storefront</h3><div class="notice">Storefront templates are not switched on yet. (Admin: run supabase/storefront_templates.sql in Supabase.)</div>':'<h3>Storefront</h3><div class="notice err">'+esc(fixErr(r.error.message))+'</div>';return false}
  st=r.data;info=null;hours=exc=secs=null;
  if(st.layout&&st.layout.template_key){const s=await sb.rpc('shop_storefront',{p_vendor:vendor.id,p_preview:true});if(!s.error)info=s.data}
  if(info&&canSec&&!prods){const p=await sb.from('products').select('id,name,active').eq('vendor_id',vendor.id).order('name').limit(500);prods=p.error?[]:(p.data||[])}
  return true};
 const reqHtml=r=>{const [lab,cls]=STATE[r.state]||[r.status,'off'];const b=r.bill||{};
  const exp=r.state==='waiting_payment'&&r.decided_at?new Date(new Date(r.decided_at).getTime()+30*864e5):null;
  return `<li class="sfs-req"><div><b>${esc(r.label)}</b> <span class="sfs-pill ${cls}">${esc(lab)}</span> <span class="muted">${r.request_type==='change'?'Change':'New'} · asked ${esc(dt(r.created_at))}</span></div>
   ${r.state==='pending'?`<p class="muted">Quoted: ${r.fee_quoted_cents==null?'price not set yet':money(r.fee_quoted_cents)}. Carriacou Connect will approve or deny it.</p>${st.can_request?`<button type="button" class="btn ghost" data-cancel="${esc(r.id)}">Cancel request</button>`:''}`:''}
   ${r.state==='waiting_payment'?`<p>${money(b.invoice_cents)} still to pay${b.from_funds_cents>0?' ('+money(b.from_funds_cents)+' already taken from CC Cash)':''}. The template switches on as soon as it is paid.${exp?' If it is not paid by <b>'+esc(dOnly(exp))+'</b> the request is cancelled and any CC Cash taken for it is returned.':''}</p>${st.can_pay?`<p><button type="button" class="btn" data-pay="${esc(r.id)}">Pay ${money(b.invoice_cents)} from CC Cash</button> <span class="muted">Balance: ${money(st.balance_cents)}</span> <a href="funds.html">Top up CC Cash</a></p>`:'<p class="muted">The owner or a sub-admin can pay it.</p>'}`:''}
   ${r.state==='live'?`<p class="muted">${r.fee_waived?'Fee waived by Carriacou Connect. ':r.fee_billed_cents>0?'Paid '+money(r.fee_billed_cents)+'. ':'No fee. '}Switched on ${esc(dt(r.live_at))}.</p>`:''}
   ${r.state==='denied'?`<p><b>Reason:</b> ${esc(r.deny_reason)}</p><p class="muted">You can fix this and ask again straight away.</p>`:''}
   ${r.state==='cancelled'?`<p class="muted">${esc(r.cancel_reason||'Cancelled')}</p>`:''}
   ${r.admin_note&&r.state!=='denied'?`<p class="muted">Note from Carriacou Connect: ${esc(r.admin_note)}</p>`:''}</li>`};
 const statusHtml=()=>{const L=st.layout||{},lab=L.label||'';
  if(L.custom)return `<div class="notice">Your shop has a <b>custom layout</b> built by Carriacou Connect. Templates are paused while it is on${lab?' (your '+esc(lab)+' template is kept)':''}.</div>`;
  if(L.live&&L.in_grace)return `<div class="notice err" role="alert"><b>Your plan no longer includes the ${esc(lab)} template.</b> It stays on until <b>${esc(dt(L.grace_until))}</b>. ${['plus','pro'].includes(st.tier)?'Templates on your plan need the add-on: request the template again below to pay it and keep it.':'Upgrade to Plus+ or higher to keep it.'} After that date your shop shows the default layout. Your template settings are kept.</div>`;
  if(L.live)return `<div class="notice ok">Your shop uses the <b>${esc(lab)}</b> template. <a href="vendor.html?id=${encodeURIComponent(vendor.id)}" target="_blank" rel="noopener">View your shop page</a></div>`;
  if(L.template_key&&L.mode==='template')return `<div class="notice">Your <b>${esc(lab)}</b> template is saved but switched off because your plan does not cover it. Move to Plus+ or higher to switch it back on, free. Your settings are kept.</div>`;
  if(L.template_key)return `<div class="notice">Your <b>${esc(lab)}</b> template is saved but switched off. Your shop shows the default layout.</div>`;
  return `<p class="muted">Your shop uses the default layout. A storefront template gives it a ready-made look for your kind of business: banner and logo, menu sections or category tiles, opening hours and ready time.</p>`};
 const tplHtml=()=>{const locked=!['plus','pro','enterprise'].includes(st.tier),pending=(st.requests||[]).some(r=>r.status==='pending'),L=st.layout||{};
  return `${locked?`<div class="notice sfs-locked"><b>Locked preview.</b> Storefront templates are for Plus+, Pro and Enterprise. You can preview how your shop would look with each one.${st.can_request?' <a class="btn alt" href="tiers.html">Upgrade to Plus+</a>':''}</div>`:''}
  <ul class="sfs-tpls">${(st.templates||[]).map(q=>{const M=T()[q.template_key]||{};const isLive=L.live===q.template_key&&!L.in_grace;
   return `<li class="sfs-tpl${isLive?' on':''}"><div><b>${esc(q.label)}</b>${isLive?' <span class="sfs-pill ok">On your shop</span>':''}<p class="muted">${esc(M.blurb||'')}</p><p class="sfs-price">${esc(priceLine(q))}</p></div>
    <div class="sfs-acts"><a class="btn ghost" href="vendor.html?id=${encodeURIComponent(vendor.id)}&amp;sfpreview=${esc(q.template_key)}" target="_blank" rel="noopener">Preview</a>${!locked&&st.can_request&&!L.custom&&!pending&&!isLive?`<button type="button" class="btn" data-req="${esc(q.template_key)}">${L.template_key&&L.template_key!==q.template_key&&q.kind==='change'?'Request change':'Request'}</button>`:''}</div></li>`}).join('')}</ul>
  ${pending&&!locked?'<p class="muted">You have a request waiting. Cancel it to ask for a different template.</p>':''}
  ${!st.can_request&&!locked?'<p class="muted">Only the shop owner can request a template.</p>':''}`};
 const settingsHtml=()=>{const s=(info&&info.settings)||{},own=st.can_request;
  return `<form id="sfs-set" class="sfs-box" novalidate><h4>Look and ready time</h4>${own?'':'<p class="muted">Only the shop owner can change these.</p>'}<fieldset${own?'':' disabled'}>
   <label>Tagline <small>(up to 120 characters)</small><input id="sfs-tag" maxlength="120" value="${esc(s.tagline||'')}" placeholder="e.g. Wood-fired pizza on Main Street"></label>
   <label>Banner photo link <small>(https://, wide photo)</small><input id="sfs-ban" maxlength="500" inputmode="url" value="${esc(s.banner_url||'')}" placeholder="https://…"></label>
   <label>Logo link <small>(https://, square)</small><input id="sfs-logo" maxlength="500" inputmode="url" value="${esc(s.logo_url||'')}" placeholder="https://…"></label>
   <label>Accent colour <input id="sfs-acc" type="color" value="${esc(/^#[0-9a-f]{6}$/i.test(s.accent||'')?s.accent:'#0b7285')}"></label>
   <label>Usual ready time (minutes)<input id="sfs-ready" type="number" min="1" max="600" step="1" inputmode="numeric" value="${s.normal_ready_minutes==null?'':esc(s.normal_ready_minutes)}" placeholder="e.g. 25"></label>
   <div class="sfs-busy"><label>Busy ready time (minutes)<input id="sfs-bm" type="number" min="1" max="600" step="1" inputmode="numeric" value="${s.busy?esc(s.busy_minutes):''}" placeholder="e.g. 45"></label><label>for the next (hours)<input id="sfs-bh" type="number" min="0.5" max="12" step="0.5" inputmode="decimal" value="${s.busy?'1':''}" placeholder="1"></label></div>
   ${s.busy?`<p class="muted">Busy mode is on until ${esc(dt(s.busy_until))}. Clear the busy fields and save to end it.</p>`:''}
   <label class="chk"><input type="checkbox" id="sfs-aoc"${s.accept_orders_when_closed?' checked':''}> <span>Take orders while the shop is closed (ready once you open)</span></label>
   <p class="muted"><small>If this is off, checkout is blocked while you are closed. If it is on, the ready time counts from your next opening time.</small></p>
   <button class="btn" type="submit">Save look and ready time</button></fieldset></form>`};
 const hoursHtml=()=>{const own=st.can_request;
  return `<div class="sfs-box" id="sfs-hours"><h4>Opening hours</h4><p class="muted">Carriacou time (AST). Up to 3 opening times a day. Leave a day empty for closed. No hours at all = no badge and orders are not limited by time. Overnight hours (past midnight) are not supported yet.</p><fieldset${own?'':' disabled'}>
   ${[1,2,3,4,5,6,0].map(d=>`<div class="sfs-day"><b>${DAYS[d]}</b><div>${hours.map((h,i)=>h.weekday===d?`<span class="sfs-rng"><input type="time" data-h="${i}" data-k="opens" value="${esc(h.opens)}" aria-label="${DAYS[d]} opens"> – <input type="time" data-h="${i}" data-k="closes" value="${esc(h.closes)}" aria-label="${DAYS[d]} closes"> <button type="button" class="linkbtn" data-hdel="${i}" aria-label="Remove">✕</button></span>`:'').join('')||'<span class="muted">Closed</span>'} <button type="button" class="linkbtn" data-hadd="${d}">+ Add time</button></div></div>`).join('')}
   <h4>Special dates</h4><p class="muted">Holidays, Carnival, regatta. Past dates are dropped when you save.</p>
   ${exc.map((e,i)=>`<div class="sfs-exc"><input type="date" data-e="${i}" data-k="day" value="${esc(e.day||'')}" aria-label="Date"><select data-e="${i}" data-k="closed" aria-label="Closed or special hours"><option value="1"${e.closed?' selected':''}>Closed</option><option value="0"${e.closed?'':' selected'}>Special hours</option></select>${e.closed?'':`<input type="time" data-e="${i}" data-k="opens" value="${esc(e.opens||'')}" aria-label="Opens"><input type="time" data-e="${i}" data-k="closes" value="${esc(e.closes||'')}" aria-label="Closes">`}<input data-e="${i}" data-k="note" maxlength="120" value="${esc(e.note||'')}" placeholder="Note (optional)" aria-label="Note"><button type="button" class="linkbtn" data-edel="${i}" aria-label="Remove">✕</button></div>`).join('')}
   <p><button type="button" class="btn ghost" id="sfs-eadd">+ Add a special date</button> <button type="button" class="btn" id="sfs-hsave">Save opening hours</button></p></fieldset></div>`};
 const secHtml=()=>`<div class="sfs-box" id="sfs-secs"><h4>${(st.layout.template_key==='auto_parts'||st.layout.template_key==='building_supplies')?'Category tiles':st.layout.template_key==='food_store'?'Aisles':'Menu sections'}</h4>
   <p class="muted">Name and order your sections (up to 30), for example Pizzas, Sides, Drinks. Products not in a section show under Other items. Shoppers still find products by the usual categories in Browse.</p>
   ${canSec?`<ol class="sfs-seclist">${secs.map((x,i)=>`<li><input data-s="${i}" maxlength="60" value="${esc(x.name)}" aria-label="Section name"><button type="button" class="linkbtn" data-sup="${i}" aria-label="Move up"${i?'':' disabled'}>↑</button><button type="button" class="linkbtn" data-sdn="${i}" aria-label="Move down"${i<secs.length-1?'':' disabled'}>↓</button><button type="button" class="linkbtn" data-sdel="${i}" aria-label="Remove">✕</button></li>`).join('')}</ol>
   <p><button type="button" class="btn ghost" id="sfs-sadd">+ Add a section</button> <button type="button" class="btn" id="sfs-ssave">Save sections</button></p>
   ${(info.sections||[]).length&&prods&&prods.length?`<h4>Products in sections</h4><div class="sfs-prods">${prods.map(p=>`<label class="sfs-prod"><span>${esc(p.name)}${p.active?'':' <small class="muted">(hidden)</small>'}</span><select data-p="${esc(p.id)}"><option value="">Other items</option>${(info.sections||[]).map(s=>`<option value="${esc(s.id)}"${(info.product_sections||{})[p.id]===s.id?' selected':''}>${esc(s.name)}</option>`).join('')}</select></label>`).join('')}</div><p><button type="button" class="btn" id="sfs-psave">Save product sections</button></p>`:''}`:'<p class="muted">The owner or a sub-admin can change sections.</p>'}</div>`;
 const draw=()=>{
  if(!st)return;const L=st.layout||{},setup=!!(L.template_key&&info);
  if(setup&&!hours){hours=((info.hours||{}).hours||[]).map(h=>({weekday:h.weekday,opens:h.opens,closes:h.closes}));exc=((info.hours||{}).exceptions||[]).map(e=>({day:e.day,closed:!!e.closed,opens:e.opens||'',closes:e.closes||'',note:e.note||''}));secs=(info.sections||[]).map(s=>({id:s.id,name:s.name}))}
  el.innerHTML=`<h3>Storefront</h3>${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   ${statusHtml()}
   ${(st.requests||[]).length?`<h4>Your template requests</h4><ul class="sfs-reqs">${st.requests.slice(0,6).map(reqHtml).join('')}</ul>`:''}
   <h4>Templates</h4>${tplHtml()}
   <div id="sfs-form"></div>
   ${setup?`<h3 class="sfs-h">Set up your ${esc(L.label)} storefront</h3>${L.live?'':'<p class="muted">You can set it up now. Shoppers see it once it is switched on.</p>'}${L.live&&C.boardEntry&&C.boardEntry.isTpl(L.template_key)?C.boardEntry.studioHtml(vendor.id,C._boardNewCount):''}<p><a class="btn ghost" href="vendor.html?id=${encodeURIComponent(vendor.id)}&amp;sfpreview=1" target="_blank" rel="noopener">Preview my storefront</a></p>${settingsHtml()}${hoursHtml()}${secHtml()}${L.template_key==='restaurant'?'<div id="sfs-rs"></div>':''}${L.template_key==='food_store'?'<div id="sfs-fs"></div>':''}${L.template_key==='building_supplies'?'<div id="sfs-bs"></div>':''}${L.template_key==='auto_parts'?'<div id="sfs-au"></div>':''}<div id="sfs-pz"></div><div id="sfs-opts"></div>`:''}`;
  msg=null;wire();
  // v1.23 item options (options_studio.js): mounted once, kept across redraws of this tab
  const ph=el.querySelector('#sfs-opts');if(ph&&C.optionsStudio){if(!optsEl){optsEl=document.createElement('div');optsEl.className='sfs-box ops';optsEl.id='sfs-opts-box';C.optionsStudio.mount(optsEl,{sb,vendor,can:o.can})}ph.replaceWith(optsEl)}
  // v1.27 Restaurant tools (restaurant_studio.js): menus, dietary tags, catering settings and requests, insights
  const rsp=el.querySelector('#sfs-rs');if(rsp&&C.restaurantStudio){if(!rsEl){rsEl=document.createElement('div');rsEl.className='sfs-box rss';rsEl.id='sfs-rs-box';
   C.restaurantStudio.mount(rsEl,{sb,vendor,can:o.can,onChange:async()=>{optsEl=null;prods=null;if(await load())draw()}})}rsp.replaceWith(rsEl)}
  // v1.24 Pizzeria tools / Deals and specials (pizzeria_studio.js), above Item options so the Pizza Builder setup comes first
  const fsp=el.querySelector('#sfs-fs');if(fsp&&C.foodstoreStudio){if(!fsEl){fsEl=document.createElement('div');fsEl.className='sfs-box fss';fsEl.id='sfs-fs-box';
   C.foodstoreStudio.mount(fsEl,{sb,vendor,can:o.can,onChange:async()=>{optsEl=null;prods=null;if(await load())draw()}})}fsp.replaceWith(fsEl)}
  const bsp=el.querySelector('#sfs-bs');if(bsp&&C.buildingStudio){if(!bsEl){bsEl=document.createElement('div');bsEl.className='sfs-box bss';bsEl.id='sfs-bs-box';
   C.buildingStudio.mount(bsEl,{sb,vendor,can:o.can,onChange:async()=>{optsEl=null;prods=null;if(await load())draw()}})}bsp.replaceWith(bsEl)}
  const aup=el.querySelector('#sfs-au');if(aup&&C.automotiveStudio){if(!auEl){auEl=document.createElement('div');auEl.className='sfs-box aus';auEl.id='sfs-au-box';
   C.automotiveStudio.mount(auEl,{sb,vendor,can:o.can,onChange:async()=>{optsEl=null;prods=null;if(await load())draw()}})}aup.replaceWith(auEl)}
  const pz=el.querySelector('#sfs-pz');if(pz&&C.pizzeriaStudio){if(!pzEl||pzKey!==L.template_key){pzKey=L.template_key;pzEl=document.createElement('div');pzEl.className='sfs-box pzs';pzEl.id='sfs-pz-box';
   C.pizzeriaStudio.mount(pzEl,{sb,vendor,can:o.can,templateKey:L.template_key,onChange:async()=>{optsEl=null;prods=null;if(await load())draw()}})}pz.replaceWith(pzEl)}};
 const run=async(fn,okText)=>{const r=await fn();if(r.error){say(fixErr(r.error.message),false);draw();return null}if(okText)say(okText,true);await load();draw();return r};
 const wire=()=>{
  el.querySelectorAll('[data-req]').forEach(b=>b.onclick=()=>{const k=b.dataset.req,q=(st.templates||[]).find(x=>x.template_key===k)||{};const f=el.querySelector('#sfs-form');
   f.innerHTML=`<form class="sfs-box" id="sfs-rf"><h4>Request the ${esc(q.label)} template</h4><p>${esc(priceLine(q))}.</p><p class="muted">Carriacou Connect reviews every request. If it is approved, the fee is taken from your CC Cash${st.tier==='enterprise'?' (Enterprise: no fee)':''}; anything not covered is invoiced and the template switches on once it is paid.</p>
    <label>Note for Carriacou Connect (optional)<textarea id="sfs-note" rows="2" maxlength="300" placeholder="e.g. We sell pizza and drinks"></textarea></label>
    <p><button class="btn" type="submit">Send request</button> <button type="button" class="btn ghost" id="sfs-rx">Cancel</button></p></form>`;
   f.querySelector('#sfs-rx').onclick=()=>{f.innerHTML=''};
   f.querySelector('#sfs-rf').onsubmit=async e=>{e.preventDefault();e.submitter&&(e.submitter.disabled=true);await run(()=>sb.rpc('template_request_submit',{p_vendor:vendor.id,p_key:k,p_note:f.querySelector('#sfs-note').value.trim()||null}),'Request sent. You will get a notice when Carriacou Connect decides.')};
   f.scrollIntoView({block:'nearest'});f.querySelector('#sfs-note').focus()});
  el.querySelectorAll('[data-cancel]').forEach(b=>b.onclick=async()=>{if(!confirm('Cancel this template request?'))return;await run(()=>sb.rpc('template_request_cancel',{p_request:b.dataset.cancel}),'Request cancelled.')});
  el.querySelectorAll('[data-pay]').forEach(b=>b.onclick=async()=>{b.disabled=true;await run(()=>sb.rpc('template_invoice_pay',{p_request:b.dataset.pay}),'Paid from CC Cash. Your template is on.')});
  const sf=el.querySelector('#sfs-set');
  if(sf)sf.onsubmit=async e=>{e.preventDefault();const v=id=>sf.querySelector(id).value.trim();
   const ban=v('#sfs-ban'),logo=v('#sfs-logo');
   for(const [u,n] of [[ban,'banner'],[logo,'logo']])if(u&&!/^https:\/\/[^\s<>"']+$/.test(u)){say('The '+n+' link must start with https://',false);return draw()}
   await run(()=>sb.rpc('vendor_template_settings_save',{p_vendor:vendor.id,p:{tagline:v('#sfs-tag'),banner_url:ban,logo_url:logo,accent:v('#sfs-acc'),ready_minutes:v('#sfs-ready')||null,busy_minutes:v('#sfs-bm')||null,busy_hours:v('#sfs-bm')?(v('#sfs-bh')||'1'):null,accept_orders_when_closed:sf.querySelector('#sfs-aoc').checked}}),'Saved.')};
  const hb=el.querySelector('#sfs-hours');
  if(hb){
   hb.querySelectorAll('[data-h]').forEach(i=>i.onchange=()=>{hours[+i.dataset.h][i.dataset.k]=i.value});
   hb.querySelectorAll('[data-hdel]').forEach(b=>b.onclick=()=>{hours.splice(+b.dataset.hdel,1);draw()});
   hb.querySelectorAll('[data-hadd]').forEach(b=>b.onclick=()=>{const d=+b.dataset.hadd;if(hours.filter(h=>h.weekday===d).length>=3){say('Up to 3 opening times per day.',false);return draw()}hours.push({weekday:d,opens:'09:00',closes:'17:00'});draw()});
   hb.querySelectorAll('[data-e]').forEach(i=>i.onchange=()=>{const e=exc[+i.dataset.e];if(i.dataset.k==='closed'){e.closed=i.value==='1';draw()}else e[i.dataset.k]=i.value});
   hb.querySelectorAll('[data-edel]').forEach(b=>b.onclick=()=>{exc.splice(+b.dataset.edel,1);draw()});
   const ea=hb.querySelector('#sfs-eadd');if(ea)ea.onclick=()=>{exc.push({day:new Date(Date.now()+864e5).toLocaleDateString('en-CA',{timeZone:TZ}),closed:true,opens:'',closes:'',note:''});draw()};
   const hs=hb.querySelector('#sfs-hsave');if(hs)hs.onclick=async()=>{
    const bad=hours.find(h=>!h.opens||!h.closes||h.closes<=h.opens);if(bad){say(DAYS[bad.weekday]+': closing time must be after opening time (overnight hours are not supported yet).',false);return draw()}
    await run(()=>sb.rpc('vendor_hours_save',{p_vendor:vendor.id,p_hours:hours,p_exceptions:exc.filter(e=>e.day).map(e=>({day:e.day,closed:e.closed,opens:e.closed?null:e.opens,closes:e.closed?null:e.closes,note:e.note||null}))}),'Opening hours saved.')}}
  const sb2=el.querySelector('#sfs-secs');
  if(sb2&&canSec){
   sb2.querySelectorAll('[data-s]').forEach(i=>i.oninput=()=>{secs[+i.dataset.s].name=i.value});
   sb2.querySelectorAll('[data-sup]').forEach(b=>b.onclick=()=>{const i=+b.dataset.sup;[secs[i-1],secs[i]]=[secs[i],secs[i-1]];draw()});
   sb2.querySelectorAll('[data-sdn]').forEach(b=>b.onclick=()=>{const i=+b.dataset.sdn;[secs[i+1],secs[i]]=[secs[i],secs[i+1]];draw()});
   sb2.querySelectorAll('[data-sdel]').forEach(b=>b.onclick=()=>{secs.splice(+b.dataset.sdel,1);draw()});
   const sa=sb2.querySelector('#sfs-sadd');if(sa)sa.onclick=()=>{if(secs.length>=30){say('Up to 30 sections.',false);return draw()}secs.push({id:null,name:''});draw();const ins=el.querySelectorAll('#sfs-secs [data-s]');ins[ins.length-1].focus()};
   const ss=sb2.querySelector('#sfs-ssave');if(ss)ss.onclick=async()=>{if(secs.some(x=>!x.name.trim())){say('Give every section a name, or remove the empty one.',false);return draw()}
    await run(()=>sb.rpc('vendor_sections_save',{p_vendor:vendor.id,p_sections:secs.map(x=>({id:x.id,name:x.name.trim()}))}),'Sections saved.')};
   const ps=sb2.querySelector('#sfs-psave');if(ps)ps.onclick=async()=>{const cur=info.product_sections||{},map={};
    sb2.querySelectorAll('[data-p]').forEach(s=>{const was=cur[s.dataset.p]||'';if(s.value!==was)map[s.dataset.p]=s.value||null});
    if(!Object.keys(map).length){say('Nothing changed.',true);return draw()}
    await run(()=>sb.rpc('vendor_product_sections',{p_vendor:vendor.id,p_map:map}),'Product sections saved.')}}
 };
 el.innerHTML='<p class="muted">Loading…</p>';
 if(await load())draw();
}
C.storefrontStudio={mount,priceLine};
})();

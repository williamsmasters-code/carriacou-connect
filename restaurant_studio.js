// v1.27 Studio "Restaurant tools" (Storefront templates, Phase 4), shown in the Storefront tab of a Restaurant shop:
//  options starter (Portion, Sides, Add-ons attached to the dishes chosen), menus by time of day, dietary tags and catering-only trays,
//  sold out today (dishes reset overnight; options with Undo), catering settings, the catering requests inbox with priced quotes, and
//  Restaurant insights. All rules live in supabase/storefront_restaurant.sql; staff can look, reply and decline but not change prices.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const xcd=n=>'EC$'+Number(n||0).toFixed(2);
const TZ='America/Grenada';
const notOn=m=>/Could not find the function|schema cache|does not exist/i.test(m||'');
const DAYS=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
const TAGS=[['vegetarian','Vegetarian'],['vegan','Vegan'],['gluten_free','Gluten-free'],['dairy_free','Dairy-free'],['spicy','Spicy'],['contains_nuts','Contains nuts']];
const when=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})+' AST':'';
const toLocal=d=>{if(!d)return '';const p=new Intl.DateTimeFormat('en-CA',{timeZone:TZ,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hour12:false}).formatToParts(new Date(d)).reduce((a,q)=>(a[q.type]=q.value,a),{});return `${p.year}-${p.month}-${p.day}T${p.hour==='24'?'00':p.hour}:${p.minute}`};
const STATUS={new:'New',quoted:'Quote sent',accepted:'Accepted · order placed',declined:'Declined',cancelled:'Cancelled by the customer',expired:'Expired'};
async function mount(el,o){
 const {sb,vendor}=o;const canAn=!!(o.can&&o.can('analytics'));
 let S=null,IB=null,msg=null,mEd=null,tEd=null,ins=null,qEd={};
 const say=(t,ok)=>{msg={t,ok}};
 const only=!!o.inboxOnly;   // v1.27: the Orders tab shows just the catering inbox (staff reply there; they have no Storefront tab)
 const load=async()=>{const r=await sb.rpc('vendor_restaurant_setup',{p_vendor:vendor.id});
  if(only){if(r.error&&notOn(r.error.message)){el.innerHTML='';return false}S=r.error?{products:[],menus:[],options:[],groups:[],is_restaurant:true,can_edit:false,catering:{}}:r.data;
   const q=await sb.rpc('vendor_catering_inbox',{p_vendor:vendor.id});IB=q.error?null:q.data;return true}
  if(r.error){el.innerHTML='<h4>Restaurant tools</h4>'+(notOn(r.error.message)?'<div class="notice">Restaurant tools are not switched on yet. (Admin: run supabase/storefront_restaurant.sql in Supabase.)</div>':'<div class="notice err">'+esc(r.error.message)+'</div>');return false}
  S=r.data;const q=await sb.rpc('vendor_catering_inbox',{p_vendor:vendor.id});IB=q.error?null:q.data;
  if(!mEd)mEd=S.menus.map(m=>({id:m.id,name:m.name,days:m.days.slice(),starts:m.starts,ends:m.ends,active:m.active,section_ids:m.section_ids.slice(),product_ids:m.product_ids.slice()}));
  if(!tEd)tEd={products:Object.fromEntries(S.products.map(p=>[p.id,{dietary:p.dietary.slice(),catering_only:p.catering_only}])),options:Object.fromEntries(S.options.map(x=>[x.id,x.tags.slice()]))};
  return true};
 const run=async(fn,okText,after)=>{let r;try{r=await fn()}catch(e){r={error:e}}if(r.error){say(String(r.error.message||'Could not save.').replace(/^[A-Z_]+: /,''),false);draw();return null}if(okText)say(okText,true);if(typeof after==='function')after(r);await load();draw();if(o.onChange&&after===true)o.onChange();return r};
 const ed=()=>S&&S.can_edit;
 const pName=id=>(S.products.find(p=>p.id===id)||{}).name||'(removed dish)';
 const dishes=()=>S.products.filter(p=>p.active);
 // ---------- options starter ----------
 const hasG=n=>S.groups.some(g=>g.name===n);
 const starterHtml=()=>`<details class="pz-sec rs-sec"${hasG('Portion')?'':' open'}><summary><b>Dish options setup</b> ${hasG('Portion')&&hasG('Sides')?'<span class="sfs-pill ok">Ready</span>':'<span class="sfs-pill wait">Not set up</span>'}</summary>
  <p>Adds ready-made groups: <b>Portion</b> (Regular included, Large +EC$10), <b>Sides</b> (pick 2 included: rice and peas, macaroni pie, green salad, fried plantain, ground provisions) and <b>Add-ons</b> (extra meat, extra sauce, fried egg, cheese), and attaches them to the dishes you tick. Change names and prices in Item options below. Groups you already have are reused.</p>
  ${ed()?`<form id="rs-start"><fieldset class="rs-pick"><legend>Dishes</legend>${dishes().filter(p=>!p.catering_only&&p.preset_mode==='none').map(p=>`<label class="chk"><input type="checkbox" value="${esc(p.id)}"${S.groups.some(g=>g.name==='Portion'&&g.product_ids.includes(p.id))?' checked disabled':''}> ${esc(p.name)}</label>`).join('')}</fieldset>
   <label class="chk"><input type="checkbox" id="rs-notes" checked> Let customers write a note on these dishes (e.g. no onions)</label><p><button class="btn" type="submit">Add the options to these dishes</button></p></form>`:'<p class="muted">Only the shop owner or a sub-admin can change this.</p>'}</details>`;
 // ---------- menus ----------
 const menusHtml=()=>`<details class="pz-sec rs-sec" id="rs-menus"><summary><b>Menus by time of day</b> <span class="muted">(${S.menus.length})</span>${S.menus.filter(m=>m.serving).map(m=>` <span class="sfs-pill ok">${esc(m.name)}: serving now</span>`).join('')}</summary>
  <p>Create Breakfast, Lunch and Dinner (or your own) with their times in Carriacou time, and choose the sections or dishes on each. A dish can be on more than one menu. Dishes on no menu can be ordered whenever you are open. Customers can look at every menu but only order from the menus being served.</p>
  ${mEd.map((m,i)=>`<fieldset class="rs-menu" data-mi="${i}"${ed()?'':' disabled'}><legend>${esc(m.name||'New menu')}</legend>
   <div class="rs-grid"><label>Name<input data-mf="name" maxlength="40" value="${esc(m.name)}"></label><label>Starts<input type="time" data-mf="starts" value="${esc(m.starts)}"></label><label>Ends<input type="time" data-mf="ends" value="${esc(m.ends)}"></label>
   <label class="chk"><input type="checkbox" data-mf="active"${m.active?' checked':''}> Switched on</label></div>
   <div class="rs-days" role="group" aria-label="Days for ${esc(m.name)}">${[1,2,3,4,5,6,0].map(d=>`<label class="chk"><input type="checkbox" data-md="${d}"${m.days.includes(d)?' checked':''}> ${DAYS[d]}</label>`).join('')}</div>
   ${S.sections.length?`<div class="rs-pickrow"><b>Sections:</b> ${S.sections.map(s=>`<label class="chk"><input type="checkbox" data-ms="${esc(s.id)}"${m.section_ids.includes(s.id)?' checked':''}> ${esc(s.name)}</label>`).join('')}</div>`:''}
   <details class="rs-more"><summary>Single dishes on this menu (${m.product_ids.length})</summary><div class="rs-pickrow">${dishes().map(p=>`<label class="chk"><input type="checkbox" data-mp="${esc(p.id)}"${m.product_ids.includes(p.id)?' checked':''}> ${esc(p.name)}</label>`).join('')}</div></details>
   ${ed()?`<p><button type="button" class="btn ghost" data-mrm="${i}">Remove this menu</button></p>`:''}</fieldset>`).join('')}
  ${ed()?`<p>${mEd.length<8?'<button type="button" class="btn ghost" id="rs-madd">+ Add a menu</button> ':''}<button type="button" class="btn" id="rs-msave">Save menus</button></p>`:''}</details>`;
 const readMenus=()=>el.querySelectorAll('.rs-menu').forEach(f=>{const m=mEd[+f.dataset.mi];if(!m)return;
  m.name=f.querySelector('[data-mf=name]').value;m.starts=f.querySelector('[data-mf=starts]').value;m.ends=f.querySelector('[data-mf=ends]').value;m.active=f.querySelector('[data-mf=active]').checked;
  m.days=[...f.querySelectorAll('[data-md]:checked')].map(i=>+i.dataset.md);m.section_ids=[...f.querySelectorAll('[data-ms]:checked')].map(i=>i.dataset.ms);m.product_ids=[...f.querySelectorAll('[data-mp]:checked')].map(i=>i.dataset.mp)});
 // ---------- dietary tags ----------
 const tagsHtml=()=>`<details class="pz-sec rs-sec" id="rs-tags"><summary><b>Dietary tags and catering trays</b></summary>
  <p>Customers see these marks on the menu and can filter, for example Vegetarian only. Tick <b>Catering only</b> for trays that are sold only through catering quotes.</p>
  <div class="rs-tablewrap"><table class="rs-tt"><thead><tr><th scope="col">Dish</th>${TAGS.map(([,t])=>`<th scope="col">${esc(t)}</th>`).join('')}<th scope="col">Catering only</th></tr></thead><tbody>
  ${dishes().map(p=>{const v=tEd.products[p.id]||{dietary:[],catering_only:false};return `<tr><th scope="row">${esc(p.name)}</th>${TAGS.map(([k,t])=>`<td><input type="checkbox" data-pt="${esc(p.id)}" value="${k}"${v.dietary.includes(k)?' checked':''}${ed()?'':' disabled'} aria-label="${esc(p.name)}: ${esc(t)}"></td>`).join('')}<td><input type="checkbox" data-pc="${esc(p.id)}"${v.catering_only?' checked':''}${ed()?'':' disabled'} aria-label="${esc(p.name)}: catering only"></td></tr>`}).join('')}</tbody></table></div>
  ${S.options.length?`<h5>Options</h5><div class="rs-tablewrap"><table class="rs-tt"><thead><tr><th scope="col">Option</th>${TAGS.map(([,t])=>`<th scope="col">${esc(t)}</th>`).join('')}</tr></thead><tbody>
  ${S.options.map(x=>`<tr><th scope="row">${esc(x.name)} <small class="muted">${esc(x.group)}</small></th>${TAGS.map(([k,t])=>`<td><input type="checkbox" data-ot="${esc(x.id)}" value="${k}"${(tEd.options[x.id]||[]).includes(k)?' checked':''}${ed()?'':' disabled'} aria-label="${esc(x.name)}: ${esc(t)}"></td>`).join('')}</tr>`).join('')}</tbody></table></div>`:''}
  ${ed()?'<p><button type="button" class="btn" id="rs-tsave">Save tags</button></p>':''}</details>`;
 const readTags=()=>{el.querySelectorAll('[data-pt]').forEach(i=>{const v=tEd.products[i.dataset.pt];const has=v.dietary.includes(i.value);if(i.checked&&!has)v.dietary.push(i.value);if(!i.checked&&has)v.dietary=v.dietary.filter(x=>x!==i.value)});
  el.querySelectorAll('[data-pc]').forEach(i=>tEd.products[i.dataset.pc].catering_only=i.checked);
  el.querySelectorAll('[data-ot]').forEach(i=>{let v=tEd.options[i.dataset.ot]||[];if(i.checked&&!v.includes(i.value))v.push(i.value);if(!i.checked)v=v.filter(x=>x!==i.value);tEd.options[i.dataset.ot]=v})};
 // ---------- sold out today ----------
 const soldHtml=()=>`<details class="pz-sec rs-sec"><summary><b>Sold out today</b> ${S.products.filter(p=>p.sold_out).length?`<span class="sfs-pill no">${S.products.filter(p=>p.sold_out).length} sold out</span>`:''}</summary>
  <p>Dishes come back on their own at 4 AM. Options (sides, add-ons) stay sold out until you tap Undo.</p>
  <ul class="pz-sold">${dishes().map(p=>`<li><span>${esc(p.name)}</span><button type="button" class="btn ${p.sold_out?'':'ghost'}" data-so="${esc(p.id)}" data-v="${p.sold_out?'0':'1'}">${p.sold_out?'Undo: on sale again':'Sold out today'}</button></li>`).join('')}
  ${S.options.map(x=>`<li><span>${esc(x.name)} <small class="muted">${esc(x.group)}</small></span><button type="button" class="btn ${x.sold_out?'':'ghost'}" data-oso="${esc(x.id)}" data-v="${x.sold_out?'0':'1'}">${x.sold_out?'Undo: available again':'Sold out'}</button></li>`).join('')}</ul></details>`;
 // ---------- catering settings ----------
 const cs=()=>S.catering;
 const catHtml=()=>`<details class="pz-sec rs-sec" id="rs-cat"><summary><b>Catering settings</b> ${cs().enabled?'<span class="sfs-pill ok">Taking requests</span>':'<span class="sfs-pill wait">Off</span>'}</summary>
  <form id="rs-cform"><fieldset${ed()?'':' disabled'}><label class="chk"><input type="checkbox" id="rs-cen"${cs().enabled?' checked':''}> Take catering requests (customers see a Plan a catering order button)</label>
  <div class="rs-grid"><label>Notice needed (hours)<input type="number" id="rs-cnh" min="1" max="720" value="${cs().notice_hours}"></label>
   <label>Minimum people (optional)<input type="number" id="rs-cmp" min="1" max="5000" value="${cs().min_people==null?'':cs().min_people}"></label>
   <label>Minimum order EC$ (optional)<input type="number" id="rs-cmo" min="0" step="0.01" value="${cs().min_order_xcd==null?'':cs().min_order_xcd}"></label></div>
  <div class="rs-days" role="group" aria-label="Days you cater">${[1,2,3,4,5,6,0].map(d=>`<label class="chk"><input type="checkbox" data-cd="${d}"${cs().days.includes(d)?' checked':''}> ${DAYS[d]}</label>`).join('')}</div>
  <label>Note for customers (optional)<input id="rs-cnote" maxlength="300" value="${esc(cs().note||'')}" placeholder="e.g. Trays for 20 or more. Plates on request."></label>
  <p class="muted small">No deposit is taken. Catering orders are paid on pickup like other orders.</p>
  ${ed()?'<button class="btn" type="submit">Save catering settings</button>':''}</fieldset></form></details>`;
 // ---------- inbox ----------
 const qLine=(l,i,k)=>`<div class="rs-ql" data-ql="${i}"><label>Dish<select data-qp>${dishes().map(p=>`<option value="${esc(p.id)}"${l.product_id===p.id?' selected':''}>${esc(p.name)}${p.catering_only?' (catering)':''} · ${esc(xcd(p.price_xcd))}</option>`).join('')}</select></label>
  <label>Qty<input type="number" data-qq min="1" max="99" value="${l.qty}"></label><label>Price each EC$<input type="number" data-qu min="0" step="0.01" value="${l.unit_price_xcd}"></label>
  <label>Note<input data-qn maxlength="120" value="${esc(l.note||'')}"></label><button type="button" class="btn ghost" data-qrm="${k}:${i}" aria-label="Remove line ${i+1}">✕</button></div>`;
 const reqHtml=r=>{const q=qEd[r.id],open=['new','quoted'].includes(r.status),last=(r.quotes||[])[0];
  return `<li class="rs-req" data-rq="${esc(r.id)}"><div class="rs-rh"><b>${esc(when(r.event_at))}</b> · ${r.people} people · ${esc(r.customer_name||'Customer')} · ${esc(r.contact_phone)} <span class="rs-st rs-st-${esc(r.status)}">${esc(STATUS[r.status]||r.status)}</span></div>
   ${r.storefront_name?`<div class="muted small">Pick up at ${esc(r.storefront_name)}</div>`:''}<p>${esc(r.details)}${r.budget_xcd!=null?` <span class="muted">(budget ${esc(xcd(r.budget_xcd))})</span>`:''}</p>
   ${r.order_number?`<p>Order <b>#${esc(r.order_number)}</b> is in your Orders tab and the Kitchen view.</p>`:''}
   ${(r.messages||[]).length?`<ul class="rs-msgs">${r.messages.map(m=>`<li class="${m.from_shop?'me':'shop'}"><b>${m.from_shop?'You':'Customer'}:</b> ${esc(m.body)}</li>`).join('')}</ul>`:''}
   ${last?`<p class="rs-lastq">Last quote: <b>${esc(xcd(last.total_xcd))}</b> · ${esc(last.status)}${last.status==='open'?' until '+esc(when(last.expires_at)):''}</p>`:''}
   ${open&&IB.can_reply?`<form class="rs-rf" data-rq="${esc(r.id)}"><label class="sr-only" for="rsr-${esc(r.id)}">Reply</label><input id="rsr-${esc(r.id)}" maxlength="1000" placeholder="Reply to the customer"><button class="btn ghost" type="submit">Send</button> <button type="button" class="btn ghost" data-rdec="${esc(r.id)}">Decline</button></form>`:''}
   ${open&&IB.can_quote?(q?`<form class="rs-qf" data-rq="${esc(r.id)}"><h5>Quote</h5>${q.lines.map((l,i)=>qLine(l,i,r.id)).join('')}
     <p><button type="button" class="btn ghost" data-qadd="${esc(r.id)}">+ Add a line</button></p>
     <div class="rs-grid"><label>Open until<input type="datetime-local" data-qx value="${esc(q.expires)}"></label><label>Note to the customer<input data-qnote maxlength="500" value="${esc(q.note)}"></label></div>
     <p class="rs-qtot">Total: <b>${esc(xcd(q.lines.reduce((t,l)=>t+Math.round(l.qty*l.unit_price_xcd*100)/100,0)))}</b></p>
     <p><button class="btn" type="submit">Send quote</button> <button type="button" class="btn ghost" data-qx2="${esc(r.id)}">Cancel</button></p></form>`
     :`<p><button type="button" class="btn" data-qnew="${esc(r.id)}">${last?'Send a new quote':'Send a quote'}</button></p>`):''}</li>`};
 const inboxHtml=()=>!IB?'':`<details class="pz-sec rs-sec" id="rs-inbox"${IB.requests.some(r=>r.status==='new')?' open':''}><summary><b>Catering requests</b> ${IB.requests.filter(r=>r.status==='new').length?`<span class="sfs-pill wait">${IB.requests.filter(r=>r.status==='new').length} new</span>`:'<span class="muted">(none waiting)</span>'}</summary>
  ${IB.requests.length?`<ul class="rs-reqs">${IB.requests.map(reqHtml).join('')}</ul>`:'<p class="muted">No catering requests yet.</p>'}
  ${!IB.can_quote?'<p class="muted small">Only the owner or a sub-admin can send priced quotes.</p>':''}</details>`;
 const readQ=id=>{const f=el.querySelector(`.rs-qf[data-rq="${CSS.escape(id)}"]`),q=qEd[id];if(!f||!q)return;
  q.lines=[...f.querySelectorAll('.rs-ql')].map(x=>({product_id:x.querySelector('[data-qp]').value,qty:+x.querySelector('[data-qq]').value||1,unit_price_xcd:+x.querySelector('[data-qu]').value||0,note:x.querySelector('[data-qn]').value}));
  q.expires=f.querySelector('[data-qx]').value;q.note=f.querySelector('[data-qnote]').value};
 // ---------- insights ----------
 const insHtml=()=>!canAn?'':`<details class="pz-sec rs-sec" id="rs-ins"><summary><b>Restaurant insights</b> <span class="muted">(last 30 days)</span></summary>${!ins?'<p class="muted">Loading…</p>':ins.error?`<p class="notice err">${esc(ins.error)}</p>`:`
  <div class="pz-insg"><div><h5>Top dishes by menu</h5>${ins.by_menu.map(m=>`<p><b>${esc(m.menu)}</b>: ${m.dishes.map(d=>esc(d.dish)+' · '+d.qty).join(', ')}</p>`).join('')||'<p class="muted">No orders yet.</p>'}</div>
  <div><h5>Popular sides and add-ons</h5><ul>${ins.extras.map(x=>`<li>${esc(x.option)} <small class="muted">${esc(x.group)}</small> · ${x.qty}</li>`).join('')||'<li class="muted">None yet</li>'}</ul></div>
  <div><h5>Catering</h5><p>${ins.catering.orders} order${ins.catering.orders===1?'':'s'} · ${esc(xcd(ins.catering.revenue_xcd))}<br>${ins.catering.requests} request${ins.catering.requests===1?'':'s'} · quotes accepted ${ins.catering.quotes_accepted} of ${ins.catering.quotes_sent}${ins.catering.quotes_sent?` (${Math.round(100*ins.catering.quotes_accepted/ins.catering.quotes_sent)}%)`:''}</p></div></div>`}</details>`;
 const draw=()=>{if(!S)return;const was=[...el.querySelectorAll('details.rs-sec')].map(x=>x.open);
  if(only){el.hidden=!IB||(!S.is_restaurant&&!IB.requests.length);el.innerHTML=el.hidden?'':(msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:'')+inboxHtml().replace('id="rs-inbox"','id="rs-inbox-o"');
   if(was.length)el.querySelectorAll('details.rs-sec').forEach((x,i)=>{if(was[i])x.open=true});msg=null;wire();return}
  el.innerHTML=`<h4>Restaurant tools</h4>${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   ${!S.is_restaurant?'<p class="notice">These tools work while the Restaurant template is live.</p>':''}
   ${inboxHtml()}${starterHtml()}${menusHtml()}${tagsHtml()}${soldHtml()}${catHtml()}${insHtml()}`;
  if(was.length)el.querySelectorAll('details.rs-sec').forEach((x,i)=>{if(was[i])x.open=true});msg=null;wire()};
 const wire=()=>{
  const fs=el.querySelector('#rs-start');if(fs)fs.onsubmit=async e=>{e.preventDefault();const ids=[...fs.querySelectorAll('input[type=checkbox][value]:checked:not(:disabled)')].map(i=>i.value);
   if(!ids.length){say('Tick at least one dish.',false);draw();return}
   await run(()=>sb.rpc('vendor_restaurant_starter',{p_vendor:vendor.id,p:{product_ids:ids,notes:fs.querySelector('#rs-notes').checked}}),'Portion, Sides and Add-ons are on those dishes. Edit them in Item options below.',true)};
  const ma=el.querySelector('#rs-madd');if(ma)ma.onclick=()=>{readMenus();mEd.push({id:null,name:'',days:[0,1,2,3,4,5,6],starts:'11:00',ends:'15:00',active:true,section_ids:[],product_ids:[]});draw();const d=el.querySelector('#rs-menus');d.open=true;const n=el.querySelectorAll('.rs-menu [data-mf=name]');n[n.length-1].focus()};
  el.querySelectorAll('[data-mrm]').forEach(b=>b.onclick=()=>{readMenus();mEd.splice(+b.dataset.mrm,1);draw();el.querySelector('#rs-menus').open=true});
  const ms=el.querySelector('#rs-msave');if(ms)ms.onclick=async()=>{readMenus();const r=await run(()=>sb.rpc('vendor_menus_save',{p_vendor:vendor.id,p_menus:mEd}),'Menus saved.');if(r)mEd=null,await load(),draw()};
  const ts=el.querySelector('#rs-tsave');if(ts)ts.onclick=async()=>{readTags();const r=await run(()=>sb.rpc('vendor_dietary_save',{p_vendor:vendor.id,p:tEd}),'Dietary tags saved.');if(r){tEd=null;await load();draw()}};
  el.querySelectorAll('[data-so]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('vendor_product_sold_out',{p_vendor:vendor.id,p_product:b.dataset.so,p_sold_out:b.dataset.v==='1'}),b.dataset.v==='1'?'Marked sold out until 4 AM tomorrow.':'On sale again.'));
  el.querySelectorAll('[data-oso]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('vendor_option_sold_out',{p_vendor:vendor.id,p_option:b.dataset.oso,p_sold_out:b.dataset.v==='1'}),b.dataset.v==='1'?'Option marked sold out.':'Option available again.'));
  const cf=el.querySelector('#rs-cform');if(cf)cf.onsubmit=e=>{e.preventDefault();const v=s=>cf.querySelector(s).value;
   run(()=>sb.rpc('vendor_catering_settings_save',{p_vendor:vendor.id,p:{enabled:cf.querySelector('#rs-cen').checked,notice_hours:v('#rs-cnh'),min_people:v('#rs-cmp')||null,min_order_xcd:v('#rs-cmo')||null,days:[...cf.querySelectorAll('[data-cd]:checked')].map(i=>+i.dataset.cd),note:v('#rs-cnote')}}),'Catering settings saved.')};
  el.querySelectorAll('.rs-rf').forEach(f=>f.onsubmit=e=>{e.preventDefault();const i=f.querySelector('input');if(!i.value.trim())return;run(()=>sb.rpc('catering_request_message',{p_request:f.dataset.rq,p_body:i.value}),'Reply sent.')});
  el.querySelectorAll('[data-rdec]').forEach(b=>b.onclick=()=>{const f=b.closest('form'),i=f&&f.querySelector('input');run(()=>sb.rpc('vendor_catering_decline',{p_vendor:vendor.id,p_request:b.dataset.rdec,p_reason:(i&&i.value.trim())||null}),'Request declined.')});
  el.querySelectorAll('[data-qnew]').forEach(b=>b.onclick=()=>{const r=IB.requests.find(x=>x.id===b.dataset.qnew);const d=dishes()[0];const ex=new Date(Math.min(Date.now()+7*864e5,new Date(r.event_at).getTime()-36e5));
   qEd[r.id]={lines:[{product_id:d?d.id:'',qty:Math.min(99,r.people),unit_price_xcd:d?d.price_xcd:0,note:''}],expires:toLocal(ex),note:''};draw()});
  el.querySelectorAll('.rs-qf').forEach(f=>{const id=f.dataset.rq;
   f.querySelectorAll('input,select').forEach(i=>i.onchange=()=>{readQ(id);const t=f.querySelector('.rs-qtot b');if(t)t.textContent=xcd(qEd[id].lines.reduce((a,l)=>a+Math.round(l.qty*l.unit_price_xcd*100)/100,0))});
   f.querySelectorAll('[data-qp]').forEach(s=>s.addEventListener('change',()=>{const p=S.products.find(x=>x.id===s.value),u=s.closest('.rs-ql').querySelector('[data-qu]');if(p&&u){u.value=p.price_xcd;readQ(id)}}));
   const ad=f.querySelector('[data-qadd]');if(ad)ad.onclick=()=>{readQ(id);const d=dishes()[0];qEd[id].lines.push({product_id:d?d.id:'',qty:1,unit_price_xcd:d?d.price_xcd:0,note:''});draw()};
   f.querySelectorAll('[data-qrm]').forEach(b=>b.onclick=()=>{readQ(id);qEd[id].lines.splice(+b.dataset.qrm.split(':')[1],1);draw()});
   const cx=f.querySelector('[data-qx2]');if(cx)cx.onclick=()=>{delete qEd[id];draw()};
   f.onsubmit=async e=>{e.preventDefault();readQ(id);const q=qEd[id];
    const r=await run(()=>sb.rpc('vendor_catering_quote_send',{p_vendor:vendor.id,p_request:id,p:{lines:q.lines,note:q.note||null,expires_at:q.expires?q.expires+':00-04:00':null}}),'Quote sent. The customer can accept it in one tap.');if(r){delete qEd[id];draw()}}});
  const di=el.querySelector('#rs-ins');if(di)di.addEventListener('toggle',async()=>{if(di.open&&!ins){const r=await sb.rpc('vendor_restaurant_insights',{p_vendor:vendor.id,p_days:30});ins=r.error?{error:r.error.message}:r.data;draw();const d2=el.querySelector('#rs-ins');if(d2)d2.open=true}});
 };
 if(await load())draw();
 return {reload:async()=>{if(await load())draw()}};
}
C.restaurantStudio={mount};
})();

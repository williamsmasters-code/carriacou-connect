// v1.27 Restaurant template (Phase 4), customer side. Runs on top of the template menu page (storefront.js):
//  - menu tabs: the menu being served now opens first (Carriacou time); other menus can be browsed, their dishes cannot be added
//    until that menu is served (the server checks this again for every order line);
//  - dietary marks on dishes (V, VG, GF, DF, hot, nuts) and a filter such as Vegetarian only;
//  - catering-only trays are shown but not added to the cart;
//  - Plan a catering order: a request form (date and time, head count, budget, what you would like) and "Your catering requests",
//    where the shop's quote can be accepted (it becomes a normal order, scheduled for the event, paid on pickup) or declined.
// Everything comes from restaurant_menu and the catering_* functions in supabase/storefront_restaurant.sql.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const xcd=n=>'EC$'+Number(n||0).toFixed(2);
const TZ='America/Grenada';
const DIET={vegetarian:['V','Vegetarian'],vegan:['VG','Vegan'],gluten_free:['GF','Gluten-free'],dairy_free:['DF','Dairy-free'],spicy:['🌶','Spicy'],contains_nuts:['N','Contains nuts']};
const FILTERS=[['vegetarian','Vegetarian'],['vegan','Vegan'],['gluten_free','Gluten-free'],['dairy_free','Dairy-free'],['nut_free','No nuts'],['not_spicy','Not spicy']];
const DAYS=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
const daysText=d=>{d=(d||[]).slice().sort();if(d.length===7)return 'every day';if(d.join()==='1,2,3,4,5')return 'Mon to Fri';if(d.join()==='0,6')return 'weekends';return d.map(x=>DAYS[x]).join(', ')};
const when=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'})+' AST':'';
const dietHtml=t=>(t||[]).filter(x=>DIET[x]).map(x=>`<abbr class="rs-dt rs-${esc(x)}" title="${esc(DIET[x][1])}" aria-label="${esc(DIET[x][1])}">${esc(DIET[x][0])}</abbr>`).join('');
const STATUS={new:'Waiting for the shop',quoted:'Quote ready',accepted:'Accepted · ordered',declined:'Declined by the shop',cancelled:'Cancelled',expired:'Expired'};
async function enhance(el,ctx,o){
 o=o||{};let sb;try{sb=ctx.sb||await C.client()}catch(e){return}if(!sb)return;
 let r;try{r=await sb.rpc('restaurant_menu',{p_vendor:ctx.shop.id})}catch(e){return}
 if(!r||r.error||!r.data)return;const M=r.data;
 if(o.ready)try{await o.ready}catch(e){}
 const root=el.querySelector('.sf');if(!root)return;
 const items=[...root.querySelectorAll('.sf-item')],idOf=a=>{const b=a.querySelector('[data-add]');return b?b.dataset.add:(a.id||'').replace(/^sf-item-/,'')};
 const menus=M.menus||[],serving=new Set(M.serving||[]),catOnly=new Set(M.catering_only||[]);
 const menusOf=pid=>menus.filter(m=>(m.items||[]).includes(pid));
 // dietary marks and catering-only / not-served buttons
 items.forEach(a=>{const pid=idOf(a),h=a.querySelector('h3'),t=(M.dietary||{})[pid];a.dataset.diet=(t||[]).join(' ');
  if(t&&t.length&&h&&!h.querySelector('.rs-diet'))h.insertAdjacentHTML('beforeend',` <span class="rs-diet">${dietHtml(t)}</span>`);
  const b=a.querySelector('[data-add]'),ms=menusOf(pid);
  if(catOnly.has(pid)){if(b){b.disabled=true;b.textContent='Catering only';b.classList.add('rs-catbtn')}a.classList.add('rs-catonly');return}
  if(ms.length&&M.open_now!==false&&!ms.some(m=>serving.has(m.id))){if(b){b.disabled=true;b.textContent='Not served now'}
   a.classList.add('rs-later');const p=a.querySelector('.sf-txt');if(p&&!p.querySelector('.rs-when'))p.insertAdjacentHTML('beforeend',`<p class="rs-when">Served: ${ms.map(m=>esc(m.name)+' '+esc(m.label)+(m.days&&m.days.length<7?' ('+esc(daysText(m.days))+')':'')).join(' · ')}</p>`)}});
 // menu tabs + dietary filter + catering box, under the promo strip
 const box=document.createElement('div');box.className='rs-bar';const first=menus.find(m=>serving.has(m.id));let tab=first?first.id:'all';const fl=new Set();
 const present=new Set(Object.values(M.dietary||{}).flat());
 const filters=FILTERS.filter(([k])=>k==='nut_free'?present.has('contains_nuts'):k==='not_spicy'?present.has('spicy'):present.has(k));
 const paint=()=>{const m=menus.find(x=>x.id===tab);
  box.innerHTML=`${menus.length?`<div class="rs-tabs" role="tablist" aria-label="Menus">${[{id:'all',name:'Full menu'}].concat(menus).map(x=>`<button type="button" role="tab" data-tab="${esc(x.id)}" aria-selected="${tab===x.id}" class="${tab===x.id?'on':''}">${esc(x.name)}${x.label?`<small>${esc(x.label)}</small>`:''}${serving.has(x.id)?' <span class="rs-now">Serving now</span>':''}</button>`).join('')}</div>
   ${m&&!serving.has(m.id)?`<p class="rs-note" role="status">${esc(m.name)} is served ${esc(m.label)}, ${esc(daysText(m.days))}. You can look now and order while it is being served.</p>`:''}`:''}
   ${filters.length?`<div class="rs-filter" role="group" aria-label="Dietary filter"><span>Show only:</span>${filters.map(([k,t])=>`<button type="button" data-fl="${k}" aria-pressed="${fl.has(k)}" class="${fl.has(k)?'on':''}">${esc(t)}</button>`).join('')}</div>`:''}`;
  box.querySelectorAll('[data-tab]').forEach(b=>b.onclick=()=>{tab=b.dataset.tab;paint();apply()});
  box.querySelectorAll('[data-fl]').forEach(b=>b.onclick=()=>{fl.has(b.dataset.fl)?fl.delete(b.dataset.fl):fl.add(b.dataset.fl);paint();apply()})};
 const apply=()=>{const m=menus.find(x=>x.id===tab);let shown=0;
  items.forEach(a=>{const pid=idOf(a),t=(a.dataset.diet||'').split(' ').filter(Boolean);
   let on=!m||(m.items||[]).includes(pid);
   for(const f of fl){if(f==='nut_free'){if(t.includes('contains_nuts'))on=false}else if(f==='not_spicy'){if(t.includes('spicy'))on=false}else if(!t.includes(f))on=false}
   a.hidden=!on;if(on)shown++});
  root.querySelectorAll('.sf-sec').forEach(s=>{s.hidden=![...s.querySelectorAll('.sf-item')].some(a=>!a.hidden)});
  let e=root.querySelector('.rs-empty');if(!shown){if(!e){e=document.createElement('p');e.className='rs-empty muted';box.after(e)}e.textContent='No dishes match. Try another menu or filter.'}else if(e)e.remove()};
 const anchor=root.querySelector('.sf-promo')||root.querySelector('.sf-tools');anchor.after(box);paint();apply();
 // catering
 const cat=M.catering||{};if(!cat.enabled)return;
 const cb=document.createElement('section');cb.className='rs-cater';cb.id='catering';
 const user=async()=>{try{const u=await sb.auth.getSession();return u&&u.data&&u.data.session&&u.data.session.user}catch(e){return null}};
 let reqs=null,form=false,msg=null;
 const reqHtml=q=>{const qt=(q.quotes||[]).find(x=>x.status==='open')||(q.quotes||[])[0];
  return `<li class="rs-req"><div class="rs-rh"><b>${esc(when(q.event_at))}</b> · ${q.people} people <span class="rs-st rs-st-${esc(q.status)}">${esc(STATUS[q.status]||q.status)}</span></div>
   <p>${esc(q.details)}</p>${q.order_number?`<p>Order <b>#${esc(q.order_number)}</b> placed: pay on pickup. <a href="account.html">See your orders</a></p>`:''}
   ${(q.messages||[]).length?`<ul class="rs-msgs">${q.messages.map(m=>`<li class="${m.from_shop?'shop':'me'}"><b>${m.from_shop?esc(q.vendor_name):'You'}:</b> ${esc(m.body)}</li>`).join('')}</ul>`:''}
   ${qt?`<div class="rs-quote"><h4>Quote · ${esc(xcd(qt.total_xcd))} <small class="muted">${qt.status==='open'?'open until '+esc(when(qt.expires_at)):esc(qt.status)}</small></h4>
    <table><thead><tr><th scope="col">Dish</th><th scope="col">Qty</th><th scope="col">Each</th><th scope="col">Total</th></tr></thead><tbody>${qt.lines.map(l=>`<tr><td>${esc(l.name)}${l.note?`<br><small>${esc(l.note)}</small>`:''}</td><td>${l.qty}</td><td>${esc(xcd(l.unit_price_xcd))}</td><td>${esc(xcd(l.line_total_xcd))}</td></tr>`).join('')}</tbody></table>
    ${qt.note?`<p class="muted">${esc(qt.note)}</p>`:''}
    ${qt.status==='open'?`<p class="rs-acts"><button type="button" class="btn" data-acc="${esc(qt.id)}">Accept and order · ${esc(xcd(qt.total_xcd))}</button> <button type="button" class="btn ghost" data-dec="${esc(qt.id)}">Decline</button></p><p class="muted small">Accepting places an order for ${esc(when(q.event_at))}, paid on pickup. No deposit.</p>`:''}</div>`:''}
   ${['new','quoted','accepted'].includes(q.status)?`<form class="rs-msgf" data-req="${esc(q.id)}"><label class="sr-only" for="rsm-${esc(q.id)}">Message to the shop</label><input id="rsm-${esc(q.id)}" maxlength="1000" placeholder="Message to the shop"><button class="btn ghost" type="submit">Send</button>${['new','quoted'].includes(q.status)?` <button type="button" class="btn ghost" data-can="${esc(q.id)}">Cancel request</button>`:''}</form>`:''}</li>`};
 const minDt=()=>{const d=new Date(new Date(cat.earliest).getTime()+59*6e4);const p=new Intl.DateTimeFormat('en-CA',{timeZone:TZ,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hour12:false}).formatToParts(d).reduce((a,q)=>(a[q.type]=q.value,a),{});return `${p.year}-${p.month}-${p.day}T${p.hour==='24'?'00':p.hour}:00`};
 const draw=()=>{const sfs=(ctx.storefront&&ctx.storefront.siblings)||[];
  cb.innerHTML=`<h2>Catering and large orders</h2>
   <p>${esc(ctx.shop.name)} needs at least <b>${cat.notice_hours} hours'</b> notice${cat.min_people?`, for <b>${cat.min_people}</b> people or more`:''}${cat.days&&cat.days.length<7?`, on ${esc(daysText(cat.days))}`:''}. No deposit.${cat.note?' '+esc(cat.note):''}</p>
   ${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   ${form?`<form class="rs-form" id="rs-form"><div class="rs-grid">
     <label>Date and time (Carriacou time)<input type="datetime-local" id="rs-at" required min="${minDt()}" value="${minDt()}"></label>
     <label>How many people<input type="number" id="rs-ppl" required min="${cat.min_people||1}" max="5000" value="${cat.min_people||20}" inputmode="numeric"></label>
     <label>Budget (EC$, optional)<input type="number" id="rs-bud" min="0" step="0.01" inputmode="decimal"></label>
     <label>Your name<input id="rs-nm" maxlength="80" autocomplete="name"></label>
     <label>Phone<input id="rs-ph" required maxlength="20" autocomplete="tel" inputmode="tel"></label>
     ${sfs.length>1?`<label>Pick up at<select id="rs-sf">${sfs.map(s=>`<option value="${esc(s.id)}"${ctx.storefront&&ctx.storefront.id===s.id?' selected':''}>${esc(s.name)}</option>`).join('')}</select></label>`:''}</div>
     <label>What would you like?<textarea id="rs-det" required maxlength="1000" rows="3" placeholder="e.g. stew chicken and rice for 40, a vegetarian tray, drinks"></textarea></label>
     <p><button class="btn" type="submit">Send request</button> <button class="btn ghost" type="button" id="rs-x">Close</button></p></form>`
   :`<p><button type="button" class="btn" id="rs-plan">Plan a catering order</button></p>`}
   ${reqs&&reqs.length?`<h3>Your catering requests</h3><ul class="rs-reqs">${reqs.map(reqHtml).join('')}</ul>`:''}`;
  wire()};
 const load=async()=>{if(!(await user())){reqs=null;return}try{const q=await sb.rpc('my_catering_requests',{p_vendor:ctx.shop.id});reqs=q.error?null:q.data}catch(e){reqs=null}};
 const run=async(fn,okT)=>{let q;try{q=await fn()}catch(e){q={error:e}}if(q.error){msg={t:String(q.error.message||'Something went wrong').replace(/^[A-Z_]+: /,''),ok:false};draw();return null}msg=okT?{t:okT(q.data),ok:true}:null;await load();draw();return q};
 const wire=()=>{const pl=cb.querySelector('#rs-plan');if(pl)pl.onclick=async()=>{if(!(await user())){location.href='login.html?next='+encodeURIComponent('vendor.html'+location.search+'#catering');return}form=true;msg=null;draw();cb.querySelector('#rs-at').focus()};
  const x=cb.querySelector('#rs-x');if(x)x.onclick=()=>{form=false;draw()};
  const f=cb.querySelector('#rs-form');if(f)f.onsubmit=async e=>{e.preventDefault();const v=s=>{const i=f.querySelector(s);return i?i.value:''};
   const r2=await run(()=>sb.rpc('catering_request_submit',{p_vendor:ctx.shop.id,p:{event_at:v('#rs-at')?v('#rs-at')+':00-04:00':null,people:v('#rs-ppl'),budget_xcd:v('#rs-bud')||null,details:v('#rs-det'),contact_name:v('#rs-nm'),contact_phone:v('#rs-ph'),storefront_id:v('#rs-sf')||null}}),()=>'Request sent. The shop will reply here with a quote.');
   if(r2){form=false;draw()}};
  cb.querySelectorAll('[data-acc]').forEach(b=>b.onclick=async()=>{b.disabled=true;await run(()=>sb.rpc('catering_quote_accept',{p_quote:b.dataset.acc,p_payment:'pickup'}),d=>'Order #'+d.order.order_number+' placed for your event. Pay on pickup.')});
  cb.querySelectorAll('[data-dec]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('catering_quote_decline',{p_quote:b.dataset.dec}),()=>'Quote declined. The shop can send another.'));
  cb.querySelectorAll('[data-can]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('catering_request_cancel',{p_request:b.dataset.can}),()=>'Request cancelled.'));
  cb.querySelectorAll('.rs-msgf').forEach(fm=>fm.onsubmit=e=>{e.preventDefault();const i=fm.querySelector('input');if(!i.value.trim())return;run(()=>sb.rpc('catering_request_message',{p_request:fm.dataset.req,p_body:i.value}),()=>'Message sent.')})};
 const hrs=root.querySelector('.sf-hours');if(hrs)hrs.before(cb);else root.appendChild(cb);
 await load();draw();if(location.hash==='#catering')cb.scrollIntoView();
}
C.restaurant={enhance,dietHtml,DIET};
})();

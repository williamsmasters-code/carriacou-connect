// v1.25 Several storefronts (Multi_Storefront_Plan v2, Phases B and C). Sits at the top of the Storefront tab.
// Everyone on the team: the list of storefronts and a switcher. Owner: ask for another storefront (tier limit and one-off fee shown),
// cancel a waiting request, pause or reopen one. Owner and sub-admins: name, address, pickup note, which products each storefront shows,
// and (Enterprise) stock per location. Pay a storefront invoice from CC Cash. All rules are checked in supabase/storefronts.sql.
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const TZ='America/Grenada';
const money=c=>c==null?'':'EC$'+(Number(c)/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
const xcd=v=>'EC$'+Number(v||0).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
const dOnly=d=>d?new Date(d).toLocaleDateString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric'}):'';
const fixErr=m=>String(m||'Something went wrong. Try again.').replace(/^(STOREFRONT_LIMIT|STOREFRONT|CC_CASH_LOW):\s*/,'');
const notOn=m=>/Could not find the function|schema cache|does not exist/i.test(m||'');
const TL={lite:'Lite',standard:'Standard',plus:'Plus+',pro:'Pro',enterprise:'Enterprise'};
const KEYS=['pizzeria','restaurant','auto_parts','building_supplies','food_store'];
const LAB={pizzeria:'Pizzeria',restaurant:'Restaurant / Food Services',auto_parts:'Automotive Parts',building_supplies:'Building Supplies',food_store:'Food Store'};
const tLabel=k=>k?((C.storefront&&C.storefront.TEMPLATES&&C.storefront.TEMPLATES[k]||{}).label||LAB[k]||k):'Standard shop page';
const slugify=s=>String(s||'').toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-+|-+$/g,'').slice(0,50);
const pageUrl=s=>'vendor.html?s='+encodeURIComponent(s.slug);
const state=s=>{
 if(s.is_primary)return ['Main storefront','ok'];
 if(s.status==='live'&&s.grace_until&&new Date(s.grace_until)<=new Date())return ['Closed: over your plan limit','no'];
 if(s.status==='live'&&s.grace_until)return ['Open until '+dOnly(s.grace_until),'pay'];
 return ({pending:['Waiting for approval','wait'],awaiting_payment:['Approved: payment needed','pay'],live:['Open','ok'],paused:['Paused','off'],denied:['Denied','no'],cancelled:['Cancelled','off']})[s.status]||[s.status,'off']};
const quoteHtml=q=>{
 if(!q)return '';
 if(!q.eligible)return `<p class="notice">${esc(q.reason)}</p>`;
 if(q.included)return '<p class="sfm-fee"><b>Included with Enterprise:</b> no setup fee and no template fee.</p>';
 const rows=[];
 rows.push(['Storefront setup fee (one-off)',q.setup_fee_cents==null?'not set yet':money(q.setup_fee_cents)]);
 if(q.template_kind==='copy')rows.push(['Template copy fee ('+esc(q.template_label)+', already yours)'+(q.pro_discount_pct>0?', less your '+(+q.pro_discount_pct)+'% Pro discount':''),q.template_fee_cents==null?'not set yet':money(q.template_fee_cents)]);
 if(q.template_kind==='template')rows.push(['Template fee ('+esc(q.template_label)+')'+(q.pro_discount_pct>0?', less your '+(+q.pro_discount_pct)+'% Pro discount':''),q.template_fee_cents==null?'not set yet':money(q.template_fee_cents)]);
 return `<div class="sfm-fee"><table>${rows.map(r=>`<tr><td>${r[0]}</td><td>${r[1]}</td></tr>`).join('')}<tr class="tot"><td>Total, one-off</td><td>${q.fee_set?money(q.total_cents):'Confirmed on approval'}</td></tr></table>
  <p class="muted">${q.fee_set?'Nothing is charged until Carriacou Connect approves. Then it is taken from CC Cash, or invoiced if your balance is short.':'Carriacou Connect has not set this fee yet. They confirm the price when they approve, before anything is charged.'}</p></div>`};

async function mount(el,o){
 const {sb,vendor}=o;
 let D=null,sel=null,msg=null,prods=null,quote=null,pq='',lookMsg=null;
 const key='cc_sf_sel_'+vendor.id;
 const say=(t,ok)=>{msg={t,ok}};
 const load=async()=>{
  const r=await sb.rpc('vendor_storefronts',{p_vendor:vendor.id});
  if(r.error){D=null;el.innerHTML=notOn(r.error.message)?'':'<div class="notice err">Storefronts did not load: '+esc(fixErr(r.error.message))+'</div>';return false}
  D=r.data;
  if(!prods&&(D.can_edit)){const p=await sb.from('products').select('id,name,active,stock_qty,price_xcd,image_url,description,featured').eq('vendor_id',vendor.id).order('name').limit(1000);prods=p.error?[]:(p.data||[])}
  try{sel=sel||localStorage.getItem(key)}catch(e){}
  if(!D.storefronts.some(s=>s.id===sel))sel=(D.storefronts[0]||{}).id||null;
  return true};
 const sales=id=>(D.sales||[]).find(x=>x.storefront_id===id)||{orders:0,sales_xcd:0};
 const card=s=>{const [lab,cls]=state(s),own=D.can_request,ed=D.can_edit&&!['denied','cancelled'].includes(s.status),sl=sales(s.id),b=s.bill||{};
  const live=s.active&&(s.is_primary||s.status==='live');
  return `<div class="sfm-card" id="sfm-card" data-sf="${esc(s.id)}">
   <div class="sfm-head"><div><h4>${esc(s.name)} <span class="sfs-pill ${cls}">${esc(lab)}</span></h4>
    <p class="muted">${esc(tLabel(s.template_key))}${s.location_name?' · '+esc(s.location_name):''}${s.address?' · '+esc(s.address):''}</p></div>
    <div class="sfm-acts">${live&&C.boardEntry&&C.boardEntry.isTpl(s.template_key)?C.boardEntry.sfmHtml(vendor.id,C._boardNewCount):''}${live?`<a class="btn ghost sm" id="sfm-open" href="${esc(pageUrl(s))}" target="_blank" rel="noopener">Open public page</a>`:''}
    ${own&&!s.is_primary&&s.status==='live'?'<button type="button" class="btn ghost sm" id="sfm-pause">Pause</button>':''}${own&&s.status==='paused'?'<button type="button" class="btn sm" id="sfm-resume">Reopen</button>':''}</div></div>
   ${s.is_primary||['live','paused'].includes(s.status)?`<p class="sfm-sales"><b>Last 30 days:</b> ${sl.orders} order${sl.orders===1?'':'s'} · ${xcd(sl.sales_xcd)} <a href="#orders" class="muted">See orders</a></p>`:''}
   ${s.is_primary?'<p class="muted">Your main storefront is your shop page as it has always been (vendor.html?id=…). Its template and shop-wide settings are further down this tab; its own look (colours, fonts, layout) is just below.</p>':''}
   ${s.status==='pending'?`<p class="notice">Waiting for Carriacou Connect to approve.${s.quote?(s.quote.included?' No fee (Enterprise).':s.quote.fee_set?' Quoted one-off fee: <b>'+money(s.quote.total_cents)+'</b>.':' The fee is confirmed on approval.'):''}${own?' <button type="button" class="btn ghost sm" id="sfm-cancel">Cancel request</button>':''}</p>`:''}
   ${s.status==='awaiting_payment'?`<p class="notice">Approved. <b>${money(b.invoice_cents)}</b> is invoiced${b.from_funds_cents>0?' ('+money(b.from_funds_cents)+' already taken from CC Cash)':''}. It opens as soon as this is paid.${D.can_pay?' <button type="button" class="btn sm" id="sfm-pay">Pay from CC Cash</button>':''}</p>`:''}
   ${s.status==='denied'?`<p class="notice err">Denied: ${esc(s.deny_reason||'')}</p>`:''}
   ${!s.is_primary&&s.status==='live'&&s.grace_until?`<p class="notice">Your plan now allows ${D.max} storefront${D.max===1?'':'s'}. ${new Date(s.grace_until)>new Date()?'This one stays open until '+esc(dOnly(s.grace_until))+', then closes until you upgrade.':'It is closed to shoppers until you upgrade.'} <a href="tiers.html">See plans</a></p>`:''}
   <div class="sfqr-mount" id="sfqr-studio-mount"></div>
   ${ed?detailsHtml(s)+(C.look&&('look' in s)?'<div id="sfm-look" class="sfm-look"></div>':'')+productsHtml(s)+stockHtml(s):''}
  </div>`};
 const detailsHtml=s=>`<form class="sfs-box" id="sfm-det" novalidate><h4>Details</h4>${vendor.vendor_number?`<p class="muted vnum-line">Business number: <span class="vnum">${esc(vendor.vendor_number)}</span> <small>(this never changes)</small></p>`:''}<fieldset>
   <label>Name<input id="sfm-name" maxlength="80" value="${esc(s.name)}" required readonly><small class="muted">To change this name, the shop owner asks Carriacou Connect from the shop setup on the Products tab. The business number does not change.</small></label>
   <label>Web address <small>(vendor.html?s=…)</small><input id="sfm-slug" maxlength="60" value="${esc(s.slug)}" autocapitalize="none" spellcheck="false"></label>
   <label>Location name <small>(e.g. Main Street, Windward jetty)</small><input id="sfm-loc" maxlength="80" value="${esc(s.location_name||'')}"></label>
   <label>Address<input id="sfm-addr" maxlength="200" value="${esc(s.address||'')}"></label>
   <label>Phone<input id="sfm-phone" maxlength="30" inputmode="tel" value="${esc(s.phone||'')}"></label>
   <label>Pickup note <small>(shown at checkout)</small><input id="sfm-note" maxlength="200" value="${esc(s.pickup_note||'')}" placeholder="e.g. Collect at the side door"></label>
   <p><button class="btn" type="submit">Save details</button></p></fieldset></form>`;
 const productsHtml=s=>{if(!prods)return '';const chosen=new Set(s.product_ids||[]),all=s.all_products;
  return `<div class="sfs-box" id="sfm-prods"><h4>Products at this storefront</h4><p class="muted">Your shop has one product list. Choose what this storefront shows and sells.</p>
   <label class="chk"><input type="radio" name="sfm-all" value="1"${all?' checked':''}> <span>All products (${prods.length})</span></label>
   <label class="chk"><input type="radio" name="sfm-all" value="0"${all?'':' checked'}> <span>Only the products I choose${all?'':' ('+chosen.size+')'}</span></label>
   <div id="sfm-plist"${all?' hidden':''}><label>Find a product<input id="sfm-pq" value="${esc(pq)}" placeholder="Type to filter"></label>
    <ul class="sfm-plist">${prods.map(p=>`<li data-n="${esc(p.name.toLowerCase())}"><label class="chk"><input type="checkbox" data-pid="${esc(p.id)}"${chosen.has(p.id)?' checked':''}> <span>${esc(p.name)}${p.active?'':' <small class="muted">(hidden)</small>'}</span></label></li>`).join('')||'<li class="muted">No products yet.</li>'}</ul></div>
   <p><button type="button" class="btn" id="sfm-psave">Save products</button></p></div>`};
 const stockHtml=s=>{if(!prods)return '';
  if(!D.stock_per_location)return '<p class="muted sfm-stocknote">Stock per location is part of Enterprise. On other plans all storefronts share one stock count.</p>';
  const st=s.stock||{},shown=s.all_products?prods:prods.filter(p=>(s.product_ids||[]).includes(p.id));
  return `<div class="sfs-box" id="sfm-stock"><h4>Stock at this location <span class="sfs-pill ok">Enterprise</span></h4>
   <label class="chk"><input type="checkbox" id="sfm-own"${s.own_stock?' checked':''}> <span>Keep a separate stock count at ${esc(s.name)}</span></label>
   <p class="muted">Leave a count empty to use the shop's shared stock for that product. Orders at this storefront take from its own count, and a cancelled order puts it back.</p>
   <div class="tablewrap"><table class="sfm-stab"${s.own_stock?'':' hidden'} id="sfm-stab"><tr><th>Product</th><th>Shared stock</th><th>At this location</th></tr>
   ${shown.map(p=>`<tr><td>${esc(p.name)}</td><td>${p.stock_qty==null?'not tracked':esc(p.stock_qty)}</td><td><input type="number" min="0" max="1000000" step="1" inputmode="numeric" data-sq="${esc(p.id)}" value="${st[p.id]==null?'':esc(st[p.id])}" aria-label="${esc(p.name)} at this location"></td></tr>`).join('')}</table></div>
   <p><button type="button" class="btn" id="sfm-ssave">Save stock</button></p></div>`};
 const addHtml=()=>{
  if(!D.can_request)return D.storefronts.length<2?'':'<p class="muted">Only the shop owner can add storefronts.</p>';
  const full=D.used>=D.max;
  if(full)return `<div class="sfs-box sfm-add" id="sfm-add"><h4>Add a storefront</h4><p class="notice">${D.max===1?'Your '+esc(TL[D.tier]||D.tier)+' plan has 1 storefront. Pro shops can have up to 3 storefronts and Enterprise shops up to 20.':'You are using all '+D.max+' storefronts on your '+esc(TL[D.tier]||D.tier)+' plan.'+(D.tier!=='enterprise'?' Enterprise shops can have up to 20.':'')}
    ${D.tier!=='enterprise'?' <a class="btn alt sm" href="tiers.html">See plans</a>':''}</p></div>`;
  return `<form class="sfs-box sfm-add" id="sfm-add" novalidate><h4>Add a storefront</h4>
   <p class="muted">Another shop front with its own name, web address and location, using your one product list. Carriacou Connect approves each new storefront.</p><fieldset>
   <label>Name *<input id="sfa-name" maxlength="80" required placeholder="e.g. ${esc(vendor.name)} Windward"></label>
   <label>Web address <small>(vendor.html?s=…, a to z, 0 to 9 and dashes)</small><input id="sfa-slug" maxlength="60" autocapitalize="none" spellcheck="false" placeholder="made from the name"></label>
   <label>Page type<select id="sfa-tpl"><option value="">Standard shop page</option>${KEYS.map(k=>`<option value="${k}">${esc(tLabel(k))} template</option>`).join('')}</select></label>
   <label>Location name<input id="sfa-loc" maxlength="80" placeholder="e.g. Windward jetty"></label>
   <label>Address<input id="sfa-addr" maxlength="200"></label>
   <label>Phone<input id="sfa-phone" maxlength="30" inputmode="tel"></label>
   <label>Pickup note<input id="sfa-pick" maxlength="200" placeholder="e.g. Collect at the side door"></label>
   <label>Note to Carriacou Connect <small>(optional)</small><textarea id="sfa-note" maxlength="300" rows="2"></textarea></label>
   <div id="sfa-quote" aria-live="polite">${quoteHtml(quote)}</div>
   <p><button class="btn" type="submit" id="sfa-go">Ask for this storefront</button></p></fieldset></form>`};
 const draw=()=>{
  if(!D)return;const s=D.storefronts.find(x=>x.id===sel);
  el.innerHTML=`<section class="sfm" aria-labelledby="sfm-h"><h3 id="sfm-h">Your storefronts</h3>
   <p class="muted sfm-lim"><b>${D.used} of ${D.max}</b> storefront${D.max===1?'':'s'} on your ${esc(TL[D.tier]||D.tier)} plan${D.max===1?' (Pro: up to 3, Enterprise: up to 20)':''}.</p>
   ${msg?`<div class="notice${msg.ok?' ok':' err'}" role="status">${esc(msg.t)}</div>`:''}
   ${D.storefronts.length>1?`<div class="sfm-switch" role="group" aria-label="Choose a storefront">${D.storefronts.map(x=>{const [l,c]=state(x);return `<button type="button" class="sfm-chip${x.id===sel?' on':''}" data-sel="${esc(x.id)}" aria-pressed="${x.id===sel}"><b>${esc(x.name)}</b><small><span class="dot ${c}"></span>${esc(x.is_primary?'Main':l)}${x.location_name?' · '+esc(x.location_name):''}</small></button>`}).join('')}</div>`:''}
   ${s?card(s):''}${addHtml()}</section>`;
  msg=null;wire()};
 const run=async(fn,okText)=>{try{const r=await fn();if(r.error){say(fixErr(r.error.message),false)}else{if(okText)say(okText,true);await load()}}catch(e){say(fixErr(e.message),false)}draw()};
 const getQuote=async()=>{const t=(el.querySelector('#sfa-tpl')||{}).value||'';const r=await sb.rpc('storefront_fee_quote',{p_vendor:vendor.id,p_template:t||null});quote=r.error?null:r.data;const b=el.querySelector('#sfa-quote');if(b)b.innerHTML=quoteHtml(quote)};
 const wire=()=>{const $=q=>el.querySelector(q);const s=D.storefronts.find(x=>x.id===sel);
  // v1.26: this storefront's own look (look.js), with a live preview; only the owner can save it
  const qm=$('#sfqr-studio-mount');if(qm&&window.CC.storefrontQR)window.CC.storefrontQR.studio(qm,vendor,s); // v1.37 Storefront QR code
  const lk=$('#sfm-look');if(lk&&s){const note=lookMsg;lookMsg=null;C.look.editor(lk,{sb,vendor,storefront:s,products:prods,canEdit:!!D.can_request,note,onSaved:async(d,t)=>{lookMsg={t,ok:true};await load();draw();const b=el.querySelector('#sfm-look');if(b&&b.scrollIntoView)b.scrollIntoView({block:'start'})}})}
  el.querySelectorAll('[data-sel]').forEach(b=>b.onclick=()=>{sel=b.dataset.sel;try{localStorage.setItem(key,sel)}catch(e){}pq='';draw();const nb=el.querySelector('[data-sel="'+sel+'"]');if(nb)nb.focus()});
  if($('#sfm-cancel'))$('#sfm-cancel').onclick=()=>{if(confirm('Cancel this storefront request?'))run(()=>sb.rpc('storefront_request_cancel',{p_storefront:s.id}),'Request cancelled.')};
  if($('#sfm-pay'))$('#sfm-pay').onclick=()=>run(()=>sb.rpc('storefront_invoice_pay',{p_storefront:s.id}),'Paid from CC Cash. Your storefront is open.');
  if($('#sfm-pause'))$('#sfm-pause').onclick=()=>{if(confirm('Pause '+s.name+'? Shoppers cannot see it or order from it until you reopen it.'))run(()=>sb.rpc('storefront_set_paused',{p_storefront:s.id,p_paused:true}),'Paused.')};
  if($('#sfm-resume'))$('#sfm-resume').onclick=()=>run(()=>sb.rpc('storefront_set_paused',{p_storefront:s.id,p_paused:false}),'Open again.');
  const det=$('#sfm-det');if(det)det.onsubmit=e=>{e.preventDefault();const v=id=>$(id).value.trim();
   run(()=>sb.rpc('storefront_update',{p_storefront:s.id,p:{name:v('#sfm-name'),slug:v('#sfm-slug').toLowerCase(),location_name:v('#sfm-loc'),address:v('#sfm-addr'),phone:v('#sfm-phone'),pickup_note:v('#sfm-note')}}),'Details saved.')};
  el.querySelectorAll('input[name="sfm-all"]').forEach(r=>r.onchange=()=>{$('#sfm-plist').hidden=r.value==='1'&&r.checked});
  const pqi=$('#sfm-pq');if(pqi)pqi.oninput=()=>{pq=pqi.value.toLowerCase();el.querySelectorAll('.sfm-plist li[data-n]').forEach(li=>li.hidden=!!pq&&!li.dataset.n.includes(pq))};
  if(pqi&&pq)pqi.oninput();
  if($('#sfm-psave'))$('#sfm-psave').onclick=()=>{const all=(el.querySelector('input[name="sfm-all"]:checked')||{}).value!=='0';
   const ids=[...el.querySelectorAll('.sfm-plist input[data-pid]:checked')].map(x=>x.dataset.pid);
   run(()=>sb.rpc('storefront_products_set',{p_storefront:s.id,p_all:all,p_products:all?null:ids}),'Products saved.')};
  const own=$('#sfm-own');if(own)own.onchange=()=>{$('#sfm-stab').hidden=!own.checked};
  if($('#sfm-ssave'))$('#sfm-ssave').onclick=()=>{const st={};el.querySelectorAll('[data-sq]').forEach(i=>{st[i.dataset.sq]=i.value.trim()===''?null:Number(i.value)});
   run(()=>sb.rpc('storefront_stock_set',{p_storefront:s.id,p_own:own.checked,p_stock:st}),'Stock saved.')};
  const add=$('#sfm-add');
  if(add&&add.tagName==='FORM'){
   const nm=$('#sfa-name'),sl=$('#sfa-slug');let slTouched=false;
   sl.oninput=()=>{slTouched=!!sl.value};nm.oninput=()=>{if(!slTouched)sl.value=slugify(nm.value)};
   $('#sfa-tpl').onchange=getQuote;if(!quote)getQuote();
   add.onsubmit=async e=>{e.preventDefault();const v=id=>$(id).value.trim();
    if(v('#sfa-name').length<2){say('Give the storefront a name (2 to 80 characters).',false);draw();return}
    const r=await sb.rpc('storefront_request_submit',{p_vendor:vendor.id,p:{name:v('#sfa-name'),slug:v('#sfa-slug').toLowerCase(),template_key:v('#sfa-tpl')||null,location_name:v('#sfa-loc'),address:v('#sfa-addr'),phone:v('#sfa-phone'),pickup_note:v('#sfa-pick'),note:v('#sfa-note')}});
    if(r.error){say(fixErr(r.error.message),false);draw();return}
    sel=r.data.id;try{localStorage.setItem(key,sel)}catch(e){}quote=null;say('Request sent. Carriacou Connect will approve it, and you will get a notice.',true);await load();draw()}}
 };
 el.innerHTML='<p class="muted">Loading storefronts…</p>';
 if(await load())draw();
}
// public helpers for the shop page and checkout
const PICK='cc_sf_pick_v1';
const pick={get(v){try{return (JSON.parse(localStorage.getItem(PICK))||{})[v]||null}catch(e){return null}},
 set(v,id){try{const m=JSON.parse(localStorage.getItem(PICK))||{};m[v]=id;localStorage.setItem(PICK,JSON.stringify(m))}catch(e){}}};
C.storefronts={mount,pick,tLabel,pageUrl};
})();

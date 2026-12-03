// v1.30 Automotive Parts template (Phase 7), customer side, on top of the tiles storefront: vehicle picker and "fits my vehicle" filter,
// part number and tyre size search, part details badges (condition, warranty, core note), My Garage (plate and VIN are private),
// part requests and special orders with quotes, service appointments, and the fitment check at checkout.
(function(){
const C=window.CC||(window.CC={});
const TZ='America/Grenada';
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const when=d=>{try{return new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})}catch(e){return ''}};
const money=n=>(C.xcd?C.xcd(n):('EC$'+Number(n).toFixed(2)));
const vehTxt=v=>v?[v.nickname?v.nickname+' —':'',v.year,v.make,v.model,v.engine].filter(Boolean).join(' '):'';
const COND={new:'New',used:'Used',reconditioned:'Reconditioned'};
const KEY='cc_auto_vehicle';
const getVeh=()=>{try{return JSON.parse(sessionStorage.getItem(KEY)||'null')}catch(e){return null}};
const setVeh=v=>{try{v?sessionStorage.setItem(KEY,JSON.stringify(v)):sessionStorage.removeItem(KEY)}catch(e){}};
const FITTXT={fits:'Fits your vehicle',universal:'Universal',check_engine:'Check the engine or year',nofit:'Not listed for your vehicle',no_vehicle:'Choose a vehicle to check fit',no_data:'Fitment not listed'};

function badges(x,fit,veh){
 const a=[];
 if(x.part_number)a.push('<span class="au-badge">Part '+esc(x.part_number)+'</span>');
 if((x.oem_numbers||[]).length)a.push('<span class="au-badge">OEM '+esc(x.oem_numbers.join(', '))+'</span>');
 if((x.cross_numbers||[]).length)a.push('<span class="au-badge">Also '+esc(x.cross_numbers.join(', '))+'</span>');
 if(x.brand)a.push('<span class="au-badge">'+esc(x.brand)+'</span>');
 a.push('<span class="au-badge au-cond au-c-'+esc(x.condition||'new')+'">'+esc(COND[x.condition]||'New')+'</span>');
 a.push('<span class="au-badge">'+(x.warranty_text?'Warranty: '+esc(x.warranty_text):'No warranty')+'</span>');
 if(x.tyre_size)a.push('<span class="au-badge">Tyre '+esc(x.tyre_size)+'</span>');
 if(x.fluid_grade)a.push('<span class="au-badge">'+esc(x.fluid_grade)+(x.fluid_volume?' · '+esc(x.fluid_volume):'')+'</span>');
 if(x.is_heavy)a.push('<span class="au-badge au-heavy">Heavy</span>');
 if(x.special_order)a.push('<span class="au-badge au-special">Special order'+(x.lead_time_text?' · '+esc(x.lead_time_text):'')+(Number(x.deposit_pct)>0?' · '+esc(x.deposit_pct)+'% deposit':'')+'</span>');
 if(fit&&fit!=='n/a'&&(veh||fit==='universal')){const good=fit==='fits'||fit==='universal';a.push('<span class="au-badge '+(good?'au-fits':'au-nofit')+'">'+esc(fit==='fits'&&veh?'Fits your '+vehTxt(Object.assign({},veh,{nickname:null})):(FITTXT[fit]||fit))+'</span>')}
 let h='<p class="au-badges">'+a.join(' ')+'</p>';
 if(x.core_note||Number(x.core_charge_xcd)>0)h+='<p class="au-core muted">Core charge'+(Number(x.core_charge_xcd)>0?' '+esc(money(x.core_charge_xcd)):'')+': '+esc(x.core_note||'bring back your old part (settled at the shop; not added to your order)')+'</p>';
 return h;
}

async function enhance(el,ctx,opts){
 const shop=ctx.shop; if(!shop||!shop.id)return;
 let page=null, lists={makes:[]}, garage=[], logged=false, requests=[], appts=[];
 const sb=ctx.sb||(C.client&&await C.client()); if(!sb)return;
 try{const r=await sb.rpc('auto_page',{p_vendor:shop.id}); if(r.error||!r.data||!r.data.is_auto_parts)return; page=r.data;
  const l=await sb.rpc('auto_vehicle_lists'); if(!l.error&&l.data)lists=l.data;
  try{const u=await sb.auth.getSession(); logged=!!(u&&u.data&&u.data.session&&u.data.session.user)}catch(e){}
  if(logged){const g=await sb.rpc('my_garage'); if(!g.error)garage=g.data||[];
   const q=await sb.rpc('my_auto_requests',{p_vendor:shop.id}); if(!q.error)requests=q.data||[];
   const a=await sb.rpc('my_auto_appointments'); if(!a.error)appts=(a.data||[]).filter(x=>x.vendor_id===shop.id)}
 }catch(e){return}
 const prods=page.products||{}, root=el.querySelector('.sf')||el;
 root.classList.add('sf-auto-parts');
 const chips=el.querySelector('.sf-chips'); if(chips){chips.classList.add('au-cats'); chips.setAttribute('aria-label','Categories')}
 const card=id=>el.querySelector('#sf-item-'+CSS.escape(String(id).replace(/[^a-z0-9-]/gi,'')))||(el.querySelector('[data-add="'+CSS.escape(id)+'"]')&&el.querySelector('[data-add="'+CSS.escape(id)+'"]').closest('.sf-item'));
 let veh=getVeh(), fit={}, matches=null, fitsOnly=false;
 const paintCards=()=>{
  const qv=((el.querySelector('.au-q')||{}).value||'').trim().toLowerCase(), tv=((el.querySelector('.au-tyre')||{}).value||'').trim();
  el.querySelectorAll('.sf-item').forEach(art=>{
   const ad=art.querySelector('[data-add]'); const id=ad?ad.getAttribute('data-add'):null; if(!id)return;
   const txt=art.querySelector('.sf-txt');
   if(prods[id]&&txt){txt.querySelectorAll('.au-badges,.au-core').forEach(n=>n.remove()); txt.insertAdjacentHTML('beforeend',badges(prods[id],page.fitment_enabled?fit[id]:null,veh))}
   let show=true;
   if(prods[id]){if(matches&&!matches.has(id))show=false; if(fitsOnly&&fit[id]&&!['fits','universal','n/a'].includes(fit[id]))show=false}
   else{ if(tv)show=false; else if(qv&&!(art.innerText||'').toLowerCase().includes(qv))show=false }
   art.hidden=!show; art.style.display=show?'':'none'});
  const note=el.querySelector('.au-count'); if(note){const n=[...el.querySelectorAll('.sf-item')].filter(a=>!a.hidden).length; note.textContent=(matches||fitsOnly)?(n+' item'+(n===1?'':'s')+' shown'):''}
 };
 const vehArgs=()=>veh&&veh.vehicle_id?{vehicle_id:veh.vehicle_id}:(veh&&veh.make_id?{vehicle:veh}:{});
 const search=async()=>{
  const q=(el.querySelector('.au-q')||{}).value||'', tyre=(el.querySelector('.au-tyre')||{}).value||'';
  const p=Object.assign({q:q.trim()||null,tyre:tyre.trim()||null,fits_only:fitsOnly},vehArgs());
  const out=el.querySelector('.au-out');
  try{const r=await sb.rpc('auto_parts_search',{p_vendor:shop.id,p}); if(r.error){if(out)out.textContent=r.error.message||'Could not search';return}
   fit=r.data.fit||{}; matches=(q.trim()||tyre.trim())?new Set((r.data.matches||[]).map(m=>m.product_id)):null;
   if(out)out.textContent=matches&&!matches.size?'No match yet. You can ask the shop for this part below.':'';
  }catch(e){if(out)out.textContent=(e&&e.message)||'Could not search'}
  paintCards();
 };
 const hero=el.querySelector('.sf-hero')||root;
 const panel=document.createElement('section'); panel.className='au-panel';
 const makeSel=sel=>'<option value="">Make</option>'+(lists.makes||[]).map(m=>'<option value="'+esc(m.id)+'"'+(m.id===sel?' selected':'')+'>'+esc(m.name)+'</option>').join('');
 const modelSel=(mk,sel)=>{const m=(lists.makes||[]).find(x=>x.id===mk);return '<option value="">Model</option>'+((m&&m.models)||[]).map(o=>'<option value="'+esc(o.id)+'"'+(o.id===sel?' selected':'')+'>'+esc(o.name)+'</option>').join('')};
 function drawPanel(){
  const vt=veh?vehTxt(veh.vehicle_id?(garage.find(g=>g.id===veh.vehicle_id)||veh):veh):'';
  panel.innerHTML='<h2>Find the right part</h2>'
   +'<form class="au-search" role="search"><input class="au-q" type="search" maxlength="80" placeholder="Part number, OEM number or name" aria-label="Search by part number or name"><input class="au-tyre" maxlength="14" placeholder="Tyre size (205/55R16)" aria-label="Tyre size"><button class="btn" type="submit">Search</button></form>'
   +(page.fitment_enabled?'<div class="au-veh"><b>Your vehicle:</b> '+(vt?esc(vt)+' <button type="button" class="btn ghost" data-au-clear>Change</button>':'<span class="muted">none chosen</span>')
     +(vt?'':'<div class="au-pick">'+(garage.length?'<select class="au-saved"><option value="">My Garage</option>'+garage.map(g=>'<option value="'+esc(g.id)+'">'+esc(vehTxt(g))+'</option>').join('')+'</select> or ':'')
      +'<select class="au-mk">'+makeSel('')+'</select><select class="au-md"><option value="">Model</option></select><input class="au-yr" type="number" min="1950" max="2100" placeholder="Year"><input class="au-en" maxlength="40" placeholder="Engine (optional)"><button type="button" class="btn ghost" data-au-use>Use this vehicle</button></div>')
     +'<label class="chk"><input type="checkbox" class="au-fo"'+(fitsOnly?' checked':'')+'> Show only parts that fit my vehicle (and universal parts)</label></div>'
     +(logged?'<details class="au-garage"><summary>My Garage ('+garage.length+')</summary><p class="muted">Plate and VIN are optional and private: only you and this shop (on your own orders) can see them.</p>'
       +garage.map(g=>'<p>'+esc(vehTxt(g))+(g.plate?' · plate '+esc(g.plate):'')+(g.vin?' · VIN '+esc(g.vin):'')+' <button type="button" class="btn ghost" data-au-gdel="'+esc(g.id)+'">Remove</button></p>').join('')
       +'<form class="au-gform"><select name="make_id" class="au-gmk" required>'+makeSel('')+'</select><select name="model_id" class="au-gmd"><option value="">Model</option></select><input name="year" type="number" min="1950" max="2100" placeholder="Year"><input name="engine" maxlength="40" placeholder="Engine"><input name="nickname" maxlength="40" placeholder="Nickname"><input name="tyre_size" maxlength="20" placeholder="Tyre size"><input name="plate" maxlength="15" placeholder="Plate (optional, private)"><input name="vin" maxlength="20" placeholder="VIN (optional, private)"><button class="btn" type="submit">Save vehicle</button></form><p class="au-gmsg muted" hidden></p></details>':'<p class="muted"><a href="login.html">Log in</a> to save vehicles in My Garage.</p>'):'')
   +'<p class="au-out muted" role="status"></p><p class="au-count muted"></p>';
  wirePanel();
 }
 function setVehicle(v){veh=v;setVeh(v);fit={};matches=null;drawPanel();search()}
 function wirePanel(){
  const f=panel.querySelector('.au-search'); f.onsubmit=ev=>{ev.preventDefault();search()};
  const fo=panel.querySelector('.au-fo'); if(fo)fo.onchange=()=>{fitsOnly=fo.checked;search()};
  const mk=panel.querySelector('.au-mk'),md=panel.querySelector('.au-md'); if(mk)mk.onchange=()=>{md.innerHTML=modelSel(mk.value,'')};
  const use=panel.querySelector('[data-au-use]'); if(use)use.onclick=()=>{
   const saved=panel.querySelector('.au-saved'); if(saved&&saved.value){setVehicle({vehicle_id:saved.value});return}
   if(!mk.value){panel.querySelector('.au-out').textContent='Choose a make first';return}
   setVehicle({make_id:mk.value,model_id:md.value||null,year:Number(panel.querySelector('.au-yr').value)||null,engine:panel.querySelector('.au-en').value||null})};
  const cl=panel.querySelector('[data-au-clear]'); if(cl)cl.onclick=()=>{fitsOnly=false;setVehicle(null)};
  const gmk=panel.querySelector('.au-gmk'),gmd=panel.querySelector('.au-gmd'); if(gmk)gmk.onchange=()=>{gmd.innerHTML=modelSel(gmk.value,'')};
  const gf=panel.querySelector('.au-gform'); if(gf)gf.onsubmit=async ev=>{ev.preventDefault();const p={};new FormData(gf).forEach((v,k)=>{p[k]=v===''?null:v});if(p.year)p.year=Number(p.year);
   const r=await sb.rpc('garage_save',{p}); const m=panel.querySelector('.au-gmsg'); m.hidden=false;
   if(r.error){m.textContent=r.error.message||'Could not save';return} garage=r.data||[]; drawPanel(); panel.querySelector('.au-garage').open=true};
  panel.querySelectorAll('[data-au-gdel]').forEach(b=>b.onclick=async()=>{const r=await sb.rpc('garage_delete',{p_id:b.getAttribute('data-au-gdel')}); if(!r.error){garage=r.data||[]; if(veh&&veh.vehicle_id===b.getAttribute('data-au-gdel'))veh=null,setVeh(null); drawPanel()}});
 }
 drawPanel();
 (el.querySelector('.sf-promo')||hero).insertAdjacentElement('afterend',panel);
 // buy buttons keep their price; add a heavy hint
 if(veh&&!veh.vehicle_id&&!veh.make_id)veh=null;
 if(page.fitment_enabled&&veh)search(); else paintCards();

 // requests, special orders and services
 const more=document.createElement('section'); more.className='au-more';
 function drawMore(){
  let h='';
  if(page.requests_enabled||page.special_enabled)h+='<div class="au-req"><h2>'+(page.requests_enabled?'Cannot find a part?':'Special-order a part')+'</h2><p class="muted">Tell the shop what you need. It will reply here with a price'+(page.special_enabled?' and, for special orders, a deposit':'')+'.</p>'
   +(logged?'<form class="au-rform"><select name="kind">'+(page.requests_enabled?'<option value="part">Part request</option>':'')+(page.special_enabled?'<option value="special">Special order</option>':'')+'</select><input name="part_name" maxlength="120" placeholder="Part name" required><input name="part_number" maxlength="40" placeholder="Part number (optional)"><input name="contact_phone" maxlength="20" placeholder="Phone" required><textarea name="details" maxlength="1000" placeholder="Details, colour, side, anything else"></textarea><button class="btn" type="submit">Send request</button></form><p class="au-rmsg muted" hidden></p>':'<p><a href="login.html">Log in</a> to send a request.</p>');
  if(page.service_enabled)h+='<div class="au-svc"><h2>Service</h2>'+(page.services||[]).map(s=>'<div class="au-srow"><b>'+esc(s.name)+'</b> '+(s.price_from_xcd!=null?'<small>from '+esc(money(s.price_from_xcd))+'</small>':'')+' <small>'+esc(s.duration_minutes)+' min</small>'+(s.description?'<br><small class="muted">'+esc(s.description)+'</small>':'')
   +(logged?' <button type="button" class="btn ghost" data-au-book="'+esc(s.id)+'" '+(s.quote_only?'hidden':'')+'>Book a time</button> <button type="button" class="btn ghost" data-au-sq="'+esc(s.name)+'">Request a quote</button>':'')+'</div>').join('')
   +(logged?'':'<p><a href="login.html">Log in</a> to book.</p>')+'<div class="au-book" hidden></div></div>';
  const mine=requests;
  if(mine.length)h+='<div class="au-mine"><h3>Your requests</h3>'+mine.map(r=>'<div class="au-mr"><b>'+esc(r.part_name)+'</b> <small>'+esc(r.status)+'</small>'+(r.messages||[]).map(m=>'<p class="muted">'+(m.from_shop?'Shop':'You')+': '+esc(m.body)+'</p>').join('')
   +(r.quote&&r.quote.status==='open'?'<p>Quote: <b>'+esc(money(r.quote.total_xcd))+'</b>'+(Number(r.quote.deposit_xcd)>0?' · deposit '+esc(money(r.quote.deposit_xcd)):'')+' <button type="button" class="btn" data-au-qa="'+esc(r.quote.id)+'">Accept</button> <button type="button" class="btn ghost" data-au-qd="'+esc(r.quote.id)+'">Decline</button></p>':'')
   +(r.quote&&r.quote.status==='accepted'&&r.status==='accepted'?'<p>Quote accepted: <b>'+esc(money(r.quote.total_xcd))+'</b>. '+((r.quote.lines||[]).length?'<button type="button" class="btn" data-au-qp="'+esc(r.quote.id)+'">Order at this price</button>':'The shop will finish this with you directly.')+'</p>':'')
   +(['new','quoted'].includes(r.status)?'<button type="button" class="btn ghost" data-au-rc="'+esc(r.id)+'">Cancel request</button>':'')+'</div>').join('')+'</div>';
  if(appts.length)h+='<div class="au-appts"><h3>Your appointments</h3>'+appts.map(a=>'<p>'+esc(a.service)+' · '+esc(when(a.slot_start))+' · '+esc(a.status)+(['requested','confirmed'].includes(a.status)?' <button type="button" class="btn ghost" data-au-ac="'+esc(a.id)+'">Cancel</button>':'')+'</p>').join('')+'</div>';
  more.innerHTML=h; wireMore();
 }
 async function refresh(){const q=await sb.rpc('my_auto_requests',{p_vendor:shop.id}); if(!q.error)requests=q.data||[]; const a=await sb.rpc('my_auto_appointments'); if(!a.error)appts=(a.data||[]).filter(x=>x.vendor_id===shop.id); drawMore()}
 function wireMore(){
  const rf=more.querySelector('.au-rform'); if(rf)rf.onsubmit=async ev=>{ev.preventDefault();const p={};new FormData(rf).forEach((v,k)=>{p[k]=v||null});Object.assign(p,vehArgs());
   const r=await sb.rpc('auto_request_submit',{p_vendor:shop.id,p}); const m=more.querySelector('.au-rmsg'); m.hidden=false;
   if(r.error){m.textContent=r.error.message||'Could not send';return} await refresh(); const m2=more.querySelector('.au-rmsg'); if(m2){m2.hidden=false;m2.textContent='Request sent. The shop will reply here.'}};
  more.querySelectorAll('[data-au-qa]').forEach(b=>b.onclick=async()=>{await sb.rpc('auto_quote_accept',{p_quote:b.getAttribute('data-au-qa')});await refresh()});
  more.querySelectorAll('[data-au-qd]').forEach(b=>b.onclick=async()=>{await sb.rpc('auto_quote_decline',{p_quote:b.getAttribute('data-au-qd')});await refresh()});
  more.querySelectorAll('[data-au-rc]').forEach(b=>b.onclick=async()=>{await sb.rpc('auto_request_cancel',{p_request:b.getAttribute('data-au-rc')});await refresh()});
  more.querySelectorAll('[data-au-ac]').forEach(b=>b.onclick=async()=>{await sb.rpc('auto_appointment_cancel',{p_id:b.getAttribute('data-au-ac')});await refresh()});
  more.querySelectorAll('[data-au-qp]').forEach(b=>b.onclick=async()=>{
   const ph=prompt('Your contact phone number',''); if(!ph)return;
   const r=await sb.rpc('auto_quote_place',{p_quote:b.getAttribute('data-au-qp'),p_contact_phone:ph,p_plan:{[shop.id]:Object.assign({fulfilment:'pickup'},vehArgs().vehicle_id?{vehicle_id:vehArgs().vehicle_id}:{})}});
   alert(r.error?(r.error.message||'Could not place the order'):'Order placed at the quoted price.'); await refresh()});
  more.querySelectorAll('[data-au-sq]').forEach(b=>b.onclick=async()=>{
   const ph=prompt('Your contact phone number',''); if(!ph)return;
   const r=await sb.rpc('auto_request_submit',{p_vendor:shop.id,p:Object.assign({kind:'service',part_name:b.getAttribute('data-au-sq'),contact_phone:ph},vehArgs())});
   if(r.error)alert(r.error.message||'Could not send'); await refresh()});
  more.querySelectorAll('[data-au-book]').forEach(b=>b.onclick=async()=>{
   const box=more.querySelector('.au-book'); box.hidden=false; box.innerHTML='<p class="muted">Loading times…</p>';
   const s=await sb.rpc('auto_service_slots',{p_vendor:shop.id}); const slots=((s.data&&s.data.slots)||[]).filter(x=>!x.full);
   box.innerHTML=slots.length?'<form class="au-bform"><label>Time <select name="slot_start" required><option value="">Choose a time</option>'+slots.map(x=>'<option value="'+esc(x.start)+'">'+esc(when(x.start))+'</option>').join('')+'</select></label><label>Phone <input name="contact_phone" maxlength="20" required></label><label>Notes <input name="notes" maxlength="500"></label><button class="btn" type="submit">Request this time</button> <span class="au-bmsg muted"></span></form>':'<p class="muted">No times are open right now.</p>';
   const bf=box.querySelector('.au-bform'); if(bf)bf.onsubmit=async ev=>{ev.preventDefault();const p={service_id:b.getAttribute('data-au-book')};new FormData(bf).forEach((v,k)=>{p[k]=v});Object.assign(p,vehArgs());
    const r=await sb.rpc('auto_appointment_book',{p_vendor:shop.id,p}); const m=box.querySelector('.au-bmsg');
    if(r.error){m.textContent=r.error.message||'Could not book';return} m.textContent='Requested. The shop will confirm.'; await refresh()}});
 }
 drawMore();
 panel.insertAdjacentElement('afterend',more);
}

async function productPage(root,productId,vendorId){
 if(!root||!productId||!vendorId||!C.client)return;
 try{
  const sb=await C.client(); if(!sb)return;
  const r=await sb.rpc('auto_page',{p_vendor:vendorId}); if(r.error||!r.data||!r.data.is_auto_parts)return;
  const x=(r.data.products||{})[productId]; if(!x||root.querySelector('.au-badges'))return;
  let fit=null; const veh=getVeh();
  if(r.data.fitment_enabled&&veh){try{const s=await sb.rpc('auto_parts_search',{p_vendor:vendorId,p:veh.vehicle_id?{vehicle_id:veh.vehicle_id}:{vehicle:veh}}); if(!s.error)fit=(s.data.fit||{})[productId]}catch(e){}}
  const dest=root.querySelector('p:not(.price):not(.muted)')||root.querySelector('h1'); if(dest)dest.insertAdjacentHTML('afterend',badges(Object.assign({},x),r.data.fitment_enabled?fit:null,veh));
 }catch(e){}
}

async function checkout(root){
 if(!root||!C.client)return;
 const sb=await C.client(); if(!sb)return;
 const f=root.closest('form')||document.querySelector('#cform')||document.querySelector('form'); if(!f)return;
 const vids=[...f.querySelectorAll('input[name^="ful_"], .vful[data-v], [data-vendor]')].map(i=>i.name&&i.name.startsWith('ful_')?i.name.slice(4):(i.getAttribute&&(i.getAttribute('data-v')||i.getAttribute('data-vendor')))).filter(Boolean);
 let garage=[]; try{const g=await sb.rpc('my_garage'); if(!g.error)garage=g.data||[]}catch(e){}
 let lists=null; pids=(C.cart&&C.cart.lines?C.cart.lines():[]).map(l=>l.product_id).filter(Boolean); try{if(C.cart&&C.cart.getLocal)pids=[...new Set(pids.concat(Object.keys(C.cart.getLocal()||{})))]}catch(e){}
 for(const vid of [...new Set(vids)]){
  let page=null; try{const r=await sb.rpc('auto_page',{p_vendor:vid}); if(!r.error)page=r.data}catch(e){continue}
  if(!page||!page.is_auto_parts)continue;
  const box=document.createElement('div'); box.className='au-check'; box.dataset.auVendor=vid;
  let h='<h4>Automotive Parts checkout</h4>';
  if(page.fitment_enabled){
   if(!lists){try{const l=await sb.rpc('auto_vehicle_lists'); lists=l.data||{makes:[]}}catch(e){lists={makes:[]}}}
   const cur=getVeh();
   h+='<label class="au-cv">Your vehicle <select id="au_veh_'+esc(vid)+'"><option value="">No vehicle chosen</option>'+garage.map(g=>'<option value="'+esc(g.id)+'"'+(cur&&cur.vehicle_id===g.id?' selected':'')+'>'+esc(vehTxt(g))+'</option>').join('')
     +(cur&&cur.make_id?'<option value="__cur" selected>'+esc(vehTxt(cur.make?cur:{}))+(cur.make?'':'Vehicle chosen on the shop page')+'</option>':'')+'</select></label>'
     +'<div class="au-fitnote" id="au_fitnote_'+esc(vid)+'" role="status"></div>'
     +'<label class="chk au-fitbox" id="au_fitwrap_'+esc(vid)+'" hidden><input type="checkbox" id="au_fit_'+esc(vid)+'"> I have checked that these parts fit my vehicle</label>';
  }
  let slotHtml='';
  if(page.pickup&&page.pickup.enabled){
   let slots=[]; try{const s=await sb.rpc('auto_slots',{p_vendor:vid}); if(!s.error&&s.data)slots=(s.data.slots||[]).filter(x=>!x.full)}catch(e){}
   slotHtml='<label class="au-slot">Pickup time<select id="au_slot_'+esc(vid)+'" required><option value="">Choose a time</option>'+slots.map(s=>'<option value="'+esc(s.start)+'">'+esc(when(s.start))+(s.remaining!=null?' ('+s.remaining+' left)':'')+'</option>').join('')+'</select></label>';
  }
  const fee=page.heavy_delivery_enabled&&Number(page.heavy_delivery_fee_xcd)>0?'<p class="muted">Heavy-item delivery fee (when delivery is available): '+esc(money(page.heavy_delivery_fee_xcd))+'. Delivery is still coming soon — choose pickup for now.</p>':'<p class="muted">Pickup. Delivery is coming soon.</p>';
  box.innerHTML=h+slotHtml+fee;
  const radio=f.querySelector('input[name="ful_'+vid+'"]'); const wrap=radio?radio.closest('fieldset,div,.obox,.osum')||radio.parentElement:f; wrap.appendChild(box);
  const sel=box.querySelector('#au_veh_'+CSS.escape(vid));
  const check=async()=>{
   const note=box.querySelector('#au_fitnote_'+CSS.escape(vid)), wrapc=box.querySelector('#au_fitwrap_'+CSS.escape(vid)); if(!sel||!note)return;
   let vref=null; if(sel.value&&sel.value!=='__cur')vref={vehicle_id:sel.value}; else if(sel.value==='__cur'){const c=getVeh(); vref=c&&c.vehicle_id?{vehicle_id:c.vehicle_id}:c}
   const r=await sb.rpc('auto_fitment_check',{p_vendor:vid,p_vehicle:vref,p_products:pids});
   if(r.error||!r.data||!r.data.enabled){note.textContent='';wrapc.hidden=true;return}
   const bad=(r.data.lines||[]).filter(l=>!['fits','universal','n/a'].includes(l.status));
   note.innerHTML=bad.length?bad.map(l=>'<p class="au-warn">⚠ '+esc(l.name)+': '+esc(FITTXT[l.status]||l.status)+'</p>').join(''):((r.data.lines||[]).length?'<p class="au-okfit">✓ These parts fit your vehicle.</p>':'');
   wrapc.hidden=!r.data.needs_confirm; if(!r.data.needs_confirm)wrapc.querySelector('input').checked=false;
  };
  if(sel){sel.onchange=check; await check()}
 }
}

C.automotive={enhance,checkout,badges,productPage};
})();

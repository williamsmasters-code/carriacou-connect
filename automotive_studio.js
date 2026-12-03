// v1.30 Automotive Parts tools (automotive_studio.js): starter tiles, tool switches (all off until you turn them on), part details and
// vehicle fitment, pickup times, heavy-item delivery fee, service menu and appointments, requests inbox with quotes,
// vehicle orders with the special-order deposit, insights.
(function(){
const C=window.CC||(window.CC={});
const TZ='America/Grenada';
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const when=d=>{try{return new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})}catch(e){return ''}};
const money=n=>'EC$'+Number(n||0).toFixed(2);
const vehTxt=v=>v?[v.year,v.make,v.model,v.engine].filter(Boolean).join(' '):'';
const DAYN=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];

function mount(el,ctx){
 const sb=ctx.sb, vendor=ctx.vendor; let data=null, lists={makes:[]}, inbox=null, appts=null, orders=null, ins=null, msg=null, openProd=null;
 const say=(t,ok)=>{msg={t,ok:!!ok}; draw()};
 const call=async(fn,args)=>{const r=await sb.rpc(fn,args); if(r.error)throw new Error(r.error.message||'Request failed'); return r.data};
 const num=v=>{v=String(v==null?'':v).trim();return v===''?null:Number(v)};
 async function load(){
  try{data=await call('vendor_auto_setup',{p_vendor:vendor.id})}catch(e){data={is_auto_parts:false,error:e.message}}
  if(data&&data.is_auto_parts){
   try{lists=await call('auto_vehicle_lists',{})}catch(e){}
   try{inbox=await call('vendor_auto_inbox',{p_vendor:vendor.id})}catch(e){inbox={requests:[]}}
   try{appts=await call('vendor_auto_appointments',{p_vendor:vendor.id})}catch(e){appts={appointments:[]}}
   try{orders=await call('vendor_auto_orders',{p_vendor:vendor.id})}catch(e){orders={orders:[]}}
  }
 }
 const makeOpts=sel=>'<option value="">Make</option>'+(lists.makes||[]).map(m=>'<option value="'+esc(m.id)+'"'+(m.id===sel?' selected':'')+'>'+esc(m.name)+'</option>').join('');
 const modelOpts=(mk,sel)=>{const m=(lists.makes||[]).find(x=>x.id===mk);return '<option value="">Any model</option>'+((m&&m.models)||[]).map(o=>'<option value="'+esc(o.id)+'"'+(o.id===sel?' selected':'')+'>'+esc(o.name)+'</option>').join('')};
 const fitRow=f=>'<div class="au-fit" data-fit><select class="au-fmk">'+makeOpts(f&&f.make_id)+'</select><select class="au-fmd">'+modelOpts(f&&f.make_id,f&&f.model_id)+'</select>'
  +'<input class="au-fyf" type="number" min="1950" max="2100" placeholder="From year" value="'+esc((f&&f.year_from)||'')+'"><input class="au-fyt" type="number" min="1950" max="2100" placeholder="To year" value="'+esc((f&&f.year_to)||'')+'">'
  +'<input class="au-feng" maxlength="40" placeholder="Engine (optional)" value="'+esc((f&&f.engine)||'')+'"><button type="button" class="btn ghost" data-au-fdel>Remove</button></div>';
 function prodRow(p,ed){
  const d=p.details||{}, dis=ed?'':' disabled', has=!!p.details;
  const kinds=[['part','Part'],['tyre','Tyre'],['fluid','Fluid'],['accessory','Accessory']].map(k=>'<option value="'+k[0]+'"'+((d.kind||'part')===k[0]?' selected':'')+'>'+k[1]+'</option>').join('');
  const conds=[['new','New'],['used','Used'],['reconditioned','Reconditioned']].map(k=>'<option value="'+k[0]+'"'+((d.condition||'new')===k[0]?' selected':'')+'>'+k[1]+'</option>').join('');
  return '<details class="aus-prod" data-pid="'+esc(p.id)+'"'+(openProd===p.id?' open':'')+'><summary><b>'+esc(p.name)+'</b> · '+esc(money(p.price_xcd))+(has?' · '+esc(d.kind||'part')+(d.part_number?' · '+esc(d.part_number):''):' · <span class="muted">no part details</span>')+'</summary>'
   +'<div class="aus-grid">'
   +'<label>Type <select class="au-kind"'+dis+'>'+kinds+'</select></label>'
   +'<label>Part number <input class="au-pn" maxlength="40" value="'+esc(d.part_number||'')+'"'+dis+'></label>'
   +'<label>OEM numbers (comma separated) <input class="au-oem" value="'+esc((d.oem_numbers||[]).join(', '))+'"'+dis+'></label>'
   +'<label>Cross-references (comma separated) <input class="au-cross" value="'+esc((d.cross_numbers||[]).join(', '))+'"'+dis+'></label>'
   +'<label>Brand <input class="au-brand" maxlength="40" value="'+esc(d.brand||'')+'"'+dis+'></label>'
   +'<label>Condition <select class="au-cond"'+dis+'>'+conds+'</select></label>'
   +'<label>Warranty (for example 90 days, or leave blank) <input class="au-warr" maxlength="120" value="'+esc(d.warranty_text||'')+'"'+dis+'></label>'
   +'<label>Core charge, EC$ (a note only; not added to the order) <input class="au-core" type="number" min="0" step="0.01" value="'+esc(d.core_charge_xcd==null?'':d.core_charge_xcd)+'"'+dis+'></label>'
   +'<label>Core / exchange note <input class="au-cnote" maxlength="200" value="'+esc(d.core_note||'')+'"'+dis+'></label>'
   +'<label>Tyre width / profile / rim <span class="au-tyre"><input class="au-tw" type="number" min="100" max="500" placeholder="205" value="'+esc(d.tyre_width||'')+'"'+dis+'> <input class="au-ta" type="number" min="20" max="95" placeholder="55" value="'+esc(d.tyre_aspect||'')+'"'+dis+'> <input class="au-tr" type="number" min="10" max="30" placeholder="16" value="'+esc(d.tyre_rim||'')+'"'+dis+'></span></label>'
   +'<label>Fluid grade <input class="au-fg" maxlength="30" placeholder="5W-30" value="'+esc(d.fluid_grade||'')+'"'+dis+'></label>'
   +'<label>Fluid size <input class="au-fv" maxlength="30" placeholder="4 L" value="'+esc(d.fluid_volume||'')+'"'+dis+'></label>'
   +'<label class="chk"><input type="checkbox" class="au-uni"'+(d.universal?' checked':'')+dis+'> Universal (fits any vehicle)</label>'
   +'<label class="chk"><input type="checkbox" class="au-heavy"'+(p.is_heavy?' checked':'')+dis+'> Heavy item</label>'
   +'<label class="chk"><input type="checkbox" class="au-spc"'+(d.special_order?' checked':'')+dis+'> Special order (deposit recorded when the special-order tool is on)</label>'
   +'<label>Deposit % <input class="au-dep" type="number" min="1" max="100" step="1" value="'+esc(d.deposit_pct||'')+'"'+dis+'></label>'
   +'<label>Lead time <input class="au-lead" maxlength="80" placeholder="7 to 10 days" value="'+esc(d.lead_time_text||'')+'"'+dis+'></label>'
   +'</div><h5>Fits these vehicles</h5><div class="au-fits">'+((d.fitment||[]).map(fitRow).join(''))+'</div>'
   +(ed?'<p><button type="button" class="btn ghost" data-au-fadd>Add a vehicle</button> <button type="button" class="btn" data-au-psave="'+esc(p.id)+'">Save part details</button>'+(has?' <button type="button" class="btn ghost" data-au-prem="'+esc(p.id)+'">Remove part details</button>':'')+'</p>':'')
   +'</details>';
 }
 function reqHtml(r){
  const q=r.quote, open=['new','quoted'].includes(r.status);
  return '<div class="aus-req"><p><b>'+esc(r.part_name)+'</b>'+(r.part_number?' · '+esc(r.part_number):'')+' <small>('+esc(r.kind==='part'?'part request':r.kind==='special'?'special order':'service quote')+') · '+esc(r.status)+' · '+esc(r.customer_name||'')+' · '+esc(r.contact_phone||'')+'</small></p>'
   +(r.vehicle?'<p class="muted">'+esc(vehTxt(r.vehicle))+'</p>':'')+(r.details?'<p>'+esc(r.details)+'</p>':'')
   +(r.messages||[]).map(m=>'<p class="aus-msg"><small>'+(m.from_shop?'You':'Customer')+':</small> '+esc(m.body)+'</p>').join('')
   +(q?'<p class="muted">Quote '+esc(money(q.total_xcd))+(Number(q.deposit_xcd)>0?' · deposit '+esc(money(q.deposit_xcd)):'')+' · '+esc(q.status)+'</p>':'')
   +(open?'<div class="aus-reply" data-rid="'+esc(r.id)+'"><input class="au-rmsg" maxlength="1000" placeholder="Reply to the customer"><button type="button" class="btn ghost" data-au-reply>Send</button> '
     +'<input class="au-qtot" type="number" min="0" step="0.01" placeholder="Quote total EC$"><input class="au-qdep" type="number" min="0" step="0.01" placeholder="Deposit EC$"><input class="au-qnote" maxlength="500" placeholder="Quote note"><button type="button" class="btn" data-au-quote>Send quote</button> <button type="button" class="btn ghost" data-au-decline>Decline</button></div>':'')
   +'</div>';
 }
 function draw(){
  if(!data||!data.is_auto_parts){el.innerHTML='';return}
  const ed=!!data.can_edit, dis=ed?'':' disabled', rules=data.pickup||{}, sr=data.service_rules||{};
  const dayBox=(r,cls,dflt)=>[0,1,2,3,4,5,6].map(d=>'<label class="au-d"><input type="checkbox" class="'+cls+'" data-day="'+d+'"'+((r.days||dflt).map(Number).includes(d)?' checked':'')+dis+'> '+DAYN[d]+'</label>').join('');
  const sw=(id,label,on,hint)=>'<label class="chk"><input type="checkbox" id="'+id+'"'+(on?' checked':'')+dis+'> '+label+'</label><p class="muted">'+hint+'</p>';
  el.innerHTML=`<h3 class="sfs-h">Automotive Parts tools</h3>
   ${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   <div class="aus-box"><h4>Category tiles</h4>
    <p class="muted">Starter tiles: Brakes, Filters, Electrical, Suspension, Engine, Body, Tyres, Fluids. Existing names are kept.</p>
    <p><button type="button" class="btn" id="au-starter" ${dis}>Add starter tiles</button></p>
    ${(data.sections||[]).length?'<p>'+data.sections.map(a=>esc(a.name)).join(' · ')+'</p>':''}</div>
   <div class="aus-box"><h4>Tools (all off until you turn them on)</h4>
    ${sw('au-fit-en','Vehicle picker, “fits my vehicle” filter and a fitment check at checkout',data.fitment_enabled,'Customers can still buy a part that is not marked as fitting after they confirm they have checked it fits.')}
    ${sw('au-req-en','Part requests (customers ask for a part you do not list)',data.requests_enabled,'Requests land in your inbox below. You reply, quote a price, or say it is not available.')}
    ${sw('au-spc-en','Special-order parts with a deposit',data.special_enabled,'For parts marked Special order, the order records a deposit (a percentage you set). You mark it received when the customer pays you; no new payment method is added.')}
    ${sw('au-svc-en','Service appointments and service quote requests',data.service_enabled,'Set your service menu and hours below too. Customers book a time slot; you confirm it.')}
    <h5>Heavy-item delivery fee</h5>
    <label class="chk"><input type="checkbox" id="au-hv-en" ${data.heavy_delivery_enabled?'checked':''} ${dis}> Add a fee when a heavy item is delivered</label>
    <label>Fee EC$ <input id="au-hv-fee" type="number" min="0" step="0.01" value="${esc(data.heavy_delivery_fee_xcd||0)}" ${dis}></label>
    <label>Charged <select id="au-hv-basis" ${dis}>${[['flat','as a flat fee'],['vehicle','by vehicle size'],['weight','by weight']].map(b=>'<option value="'+b[0]+'"'+(data.heavy_delivery_basis===b[0]?' selected':'')+'>'+b[1]+'</option>').join('')}</select></label>
    <p class="muted">Off and EC$0 by default. Delivery is still coming soon on the platform, so nothing is charged yet; mark heavy items on the parts below.</p>
    <p><button type="button" class="btn" id="au-settings-save" ${dis}>Save tools</button></p></div>
   <div class="aus-box"><h4>Pickup times</h4>
    <label class="chk"><input type="checkbox" id="au-pk-en" ${rules.enabled?'checked':''} ${dis}> Customers must choose a pickup slot (off until you switch it on)</label>
    <div class="au-days">${dayBox(rules,'au-pk-day',[1,2,3,4,5,6])}</div>
    <label>Opens <input id="au-pk-op" type="time" value="${esc((rules.opens||'08:00').slice(0,5))}" ${dis}></label>
    <label>Closes <input id="au-pk-cl" type="time" value="${esc((rules.closes||'16:00').slice(0,5))}" ${dis}></label>
    <label>Slot length <select id="au-pk-mins" ${dis}>${[15,30,60].map(n=>'<option value="'+n+'"'+(Number(rules.slot_minutes||30)===n?' selected':'')+'>'+n+' minutes</option>').join('')}</select></label>
    <label>Orders per slot <input id="au-pk-cap" type="number" min="1" max="50" value="${esc(rules.capacity||5)}" ${dis}></label>
    <label>Book ahead (days) <input id="au-pk-ah" type="number" min="1" max="30" value="${esc(rules.book_ahead_days||7)}" ${dis}></label>
    <label>Cut-off (minutes before the slot) <input id="au-pk-cut" type="number" min="0" max="1440" value="${esc(rules.cutoff_minutes||60)}" ${dis}></label>
    <p><button type="button" class="btn" id="au-pk-save" ${dis}>Save pickup times</button></p></div>
   <div class="aus-box"><h4>Service menu and hours</h4>
    ${(data.services||[]).map(s=>'<p data-sid="'+esc(s.id)+'"><b>'+esc(s.name)+'</b> · '+(s.price_from_xcd!=null?'from '+esc(money(s.price_from_xcd)):'ask for a price')+' · '+esc(s.duration_minutes)+' min'+(s.quote_only?' · by quote':'')+(s.active?'':' · hidden')+' <button type="button" class="btn ghost" data-au-sdel="'+esc(s.id)+'" '+dis+'>Remove</button></p>').join('')||'<p class="muted">No services yet.</p>'}
    <div class="aus-sform"><input id="au-sn" maxlength="80" placeholder="Service name (Oil change)"><input id="au-sp" type="number" min="0" step="0.01" placeholder="Price from EC$"><input id="au-sd" type="number" min="15" max="480" step="15" placeholder="Minutes" value="60"><label class="chk"><input type="checkbox" id="au-sq"> By quote only</label><button type="button" class="btn ghost" id="au-sadd" ${dis}>Add service</button></div>
    <h5>Appointment hours</h5>
    <label class="chk"><input type="checkbox" id="au-sv-en" ${sr.enabled?'checked':''} ${dis}> Take appointment bookings (also needs the service switch above)</label>
    <div class="au-days">${dayBox(sr,'au-sv-day',[1,2,3,4,5])}</div>
    <label>Opens <input id="au-sv-op" type="time" value="${esc((sr.opens||'08:00').slice(0,5))}" ${dis}></label>
    <label>Closes <input id="au-sv-cl" type="time" value="${esc((sr.closes||'16:00').slice(0,5))}" ${dis}></label>
    <label>Slot length <select id="au-sv-mins" ${dis}>${[30,60,90,120].map(n=>'<option value="'+n+'"'+(Number(sr.slot_minutes||60)===n?' selected':'')+'>'+n+' minutes</option>').join('')}</select></label>
    <label>Vehicles per slot (bays) <input id="au-sv-cap" type="number" min="1" max="20" value="${esc(sr.capacity||2)}" ${dis}></label>
    <label>Book ahead (days) <input id="au-sv-ah" type="number" min="1" max="60" value="${esc(sr.book_ahead_days||14)}" ${dis}></label>
    <label>Cut-off (minutes) <input id="au-sv-cut" type="number" min="0" max="2880" value="${esc(sr.cutoff_minutes||120)}" ${dis}></label>
    <p><button type="button" class="btn" id="au-sv-save" ${dis}>Save appointment hours</button></p>
    <h5>Appointments</h5>
    ${((appts&&appts.appointments)||[]).map(a=>'<p><b>'+esc(a.service)+'</b> · '+esc(when(a.slot_start))+' · '+esc(a.customer_name||'')+' · '+esc(a.contact_phone||'')+' · '+esc(a.status)+(a.vehicle?' · '+esc(vehTxt(a.vehicle)):'')
      +(['requested','confirmed'].includes(a.status)?' <span data-aid="'+esc(a.id)+'"><button type="button" class="btn ghost" data-au-aset="confirmed">Confirm</button> <button type="button" class="btn ghost" data-au-aset="declined">Decline</button> <button type="button" class="btn ghost" data-au-aset="done">Done</button></span>':'')+'</p>').join('')||'<p class="muted">No upcoming appointments.</p>'}
   </div>
   <div class="aus-box"><h4>Parts: details and fitment</h4>
    <p class="muted">Part and OEM numbers (spaces and dashes are ignored in search), condition, warranty, a core-charge note, tyre size, fluid grade and the vehicles each part fits. Price is still set in Products. Products with no details sell as normal items.</p>
    <div class="aus-prods">${(data.products||[]).map(p=>prodRow(p,ed)).join('')||'<p class="muted">No products yet.</p>'}</div></div>
   <div class="aus-box"><h4>Requests inbox</h4>
    ${((inbox&&inbox.requests)||[]).map(reqHtml).join('')||'<p class="muted">No requests yet.</p>'}</div>
   <div class="aus-box"><h4>Orders with a vehicle</h4>
    <p class="muted">The customer’s plate and VIN, when they chose a saved vehicle, are shown here and on their own order only.</p>
    ${((orders&&orders.orders)||[]).map(o=>'<div class="aus-ord"><p><b>'+esc(o.order_number||'')+'</b> · '+esc(o.customer_name||'')+' · '+esc(money(o.total_xcd))+' · '+esc(o.status)
      +(o.vehicle?'<br>'+esc(vehTxt(o.vehicle))+(o.vehicle.plate?' · plate '+esc(o.vehicle.plate):'')+(o.vehicle.vin?' · VIN '+esc(o.vehicle.vin):''):'')
      +(o.fit_confirmed?'<br><small>Customer confirmed the part fits.</small>':'')
      +(Number(o.deposit_xcd)>0?'<br>Deposit '+esc(money(o.deposit_xcd))+(o.deposit_paid_at?' received':' not yet received')+' · balance '+esc(money(o.balance_xcd))+' <button type="button" class="btn ghost" data-au-dep="'+esc(o.order_id)+'" data-paid="'+(o.deposit_paid_at?'0':'1')+'" '+dis+'>'+(o.deposit_paid_at?'Undo':'Mark deposit received')+'</button>':'')
      +'</p>'+(o.lines||[]).map(l=>'<p class="muted">'+esc(l.qty)+' × '+esc(l.name)+(l.part&&l.part.part_number?' · '+esc(l.part.part_number):'')+(l.part&&l.part.fit_status&&!['fits','universal','n/a'].includes(l.part.fit_status)?' · fit not confirmed by the system':'')+'</p>').join('')+'</div>').join('')||'<p class="muted">No orders with part details yet.</p>'}
   </div>
   <div class="aus-box"><h4>Insights</h4><p class="muted">Last 30 days.</p><p><button type="button" class="btn ghost" id="au-ins-go">Load insights</button></p><div id="au-ins-out">${ins?insHtml(ins):''}</div></div>`;
  wire();
 }
 function insHtml(i){
  if(i.error)return '<p class="notice err">'+esc(i.error)+'</p>';
  return '<ul><li>Orders: '+esc(i.orders)+' · sales '+esc(money(i.sales_xcd))+'</li><li>Top makes: '+((i.top_makes||[]).map(m=>esc(m.make)+' ('+m.orders+')').join(', ')||'none yet')+'</li>'
   +'<li>Top models: '+((i.top_models||[]).map(m=>esc(m.make+' '+m.model)+' ('+m.orders+')').join(', ')||'none yet')+'</li>'
   +'<li>Part numbers searched with no match: '+((i.no_match_searches||[]).map(s=>esc(s.term)+' ×'+s.count).join(', ')||'none')+'</li>'
   +'<li>Requests: '+esc(i.requests)+' (became orders: '+esc(i.requests_ordered)+') · appointments: '+esc(i.appointments)+' · deposits to collect: '+esc(i.deposits_outstanding)+'</li></ul>';
 }
 const days=cls=>[...el.querySelectorAll('.'+cls+':checked')].map(x=>Number(x.getAttribute('data-day')));
 const v=id=>{const x=el.querySelector('#'+id);return x?x.value:''};
 const ck=id=>{const x=el.querySelector('#'+id);return !!(x&&x.checked)};
 const list=s=>String(s||'').split(',').map(x=>x.trim()).filter(Boolean);
 function collect(box){
  const q=c=>(box.querySelector(c)||{}).value||'';
  const details={kind:q('.au-kind'),part_number:q('.au-pn'),oem_numbers:list(q('.au-oem')),cross_numbers:list(q('.au-cross')),brand:q('.au-brand'),condition:q('.au-cond'),
   warranty_text:q('.au-warr'),core_charge_xcd:q('.au-core'),core_note:q('.au-cnote'),universal:box.querySelector('.au-uni').checked,tyre_width:q('.au-tw'),tyre_aspect:q('.au-ta'),tyre_rim:q('.au-tr'),
   fluid_grade:q('.au-fg'),fluid_volume:q('.au-fv'),special_order:box.querySelector('.au-spc').checked,deposit_pct:q('.au-dep'),lead_time_text:q('.au-lead')};
  const fitment=[...box.querySelectorAll('[data-fit]')].map(r=>({make_id:r.querySelector('.au-fmk').value,model_id:r.querySelector('.au-fmd').value||null,year_from:num(r.querySelector('.au-fyf').value),year_to:num(r.querySelector('.au-fyt').value),engine:r.querySelector('.au-feng').value||null})).filter(f=>f.make_id);
  return {details,fitment,is_heavy:box.querySelector('.au-heavy').checked};
 }
 const act=async(fn,args,ok)=>{try{await call(fn,args);await load();say(ok,true)}catch(e){say(e.message,false)}};
 function wire(){
  const on=(id,fn)=>{const b=el.querySelector('#'+id);if(b)b.onclick=fn};
  on('au-starter',()=>act('vendor_auto_starter',{p_vendor:vendor.id,p:{}},'Starter tiles added'));
  on('au-settings-save',()=>act('vendor_auto_settings_save',{p_vendor:vendor.id,p:{fitment_enabled:ck('au-fit-en'),requests_enabled:ck('au-req-en'),special_enabled:ck('au-spc-en'),service_enabled:ck('au-svc-en'),
    heavy_delivery_enabled:ck('au-hv-en'),heavy_delivery_fee_xcd:v('au-hv-fee')||0,heavy_delivery_basis:v('au-hv-basis'),heavy_vehicle_fees:data.heavy_vehicle_fees||{}}},'Tools saved'));
  on('au-pk-save',()=>act('vendor_pickup_rules_save',{p_vendor:vendor.id,p:{enabled:ck('au-pk-en'),days:days('au-pk-day'),opens:v('au-pk-op'),closes:v('au-pk-cl'),slot_minutes:v('au-pk-mins'),capacity:v('au-pk-cap'),book_ahead_days:v('au-pk-ah'),cutoff_minutes:v('au-pk-cut')}},'Pickup times saved'));
  on('au-sv-save',()=>act('vendor_service_rules_save',{p_vendor:vendor.id,p:{enabled:ck('au-sv-en'),days:days('au-sv-day'),opens:v('au-sv-op'),closes:v('au-sv-cl'),slot_minutes:v('au-sv-mins'),capacity:v('au-sv-cap'),book_ahead_days:v('au-sv-ah'),cutoff_minutes:v('au-sv-cut')}},'Appointment hours saved'));
  on('au-sadd',()=>act('vendor_auto_service_save',{p_vendor:vendor.id,p:{name:v('au-sn'),price_from_xcd:v('au-sp'),duration_minutes:v('au-sd'),quote_only:ck('au-sq')}},'Service added'));
  on('au-ins-go',async()=>{try{ins=await call('vendor_auto_insights',{p_vendor:vendor.id,p_days:30})}catch(e){ins={error:e.message}}draw()});
  el.querySelectorAll('[data-au-sdel]').forEach(b=>b.onclick=()=>act('vendor_auto_service_save',{p_vendor:vendor.id,p:{id:b.getAttribute('data-au-sdel'),delete:true}},'Service removed'));
  el.querySelectorAll('[data-au-aset]').forEach(b=>b.onclick=()=>act('vendor_auto_appointment_set',{p_vendor:vendor.id,p_id:b.closest('[data-aid]').getAttribute('data-aid'),p_status:b.getAttribute('data-au-aset')},'Appointment updated'));
  el.querySelectorAll('[data-au-dep]').forEach(b=>b.onclick=()=>act('vendor_auto_deposit_mark',{p_order:b.getAttribute('data-au-dep'),p_paid:b.getAttribute('data-paid')==='1'},'Deposit updated'));
  el.querySelectorAll('.aus-prod').forEach(box=>{
   box.addEventListener('toggle',()=>{if(box.open)openProd=box.getAttribute('data-pid')});
   const fits=box.querySelector('.au-fits');
   box.querySelector('[data-au-fadd]')&&(box.querySelector('[data-au-fadd]').onclick=()=>{fits.insertAdjacentHTML('beforeend',fitRow(null));bindFit(fits)});
   bindFit(fits);
   const sv=box.querySelector('[data-au-psave]');if(sv)sv.onclick=async()=>{openProd=box.getAttribute('data-pid');await act('vendor_auto_product_save',{p_vendor:vendor.id,p_product:box.getAttribute('data-pid'),p:collect(box)},'Part details saved')};
   const rm=box.querySelector('[data-au-prem]');if(rm)rm.onclick=async()=>{openProd=box.getAttribute('data-pid');await act('vendor_auto_product_save',{p_vendor:vendor.id,p_product:box.getAttribute('data-pid'),p:{remove_details:true}},'Part details removed')};
  });
  el.querySelectorAll('.aus-reply').forEach(b=>{
   const rid=b.getAttribute('data-rid');
   b.querySelector('[data-au-reply]').onclick=()=>{const t=b.querySelector('.au-rmsg').value;if(t.trim())act('auto_request_message',{p_request:rid,p_body:t},'Reply sent')};
   b.querySelector('[data-au-quote]').onclick=()=>act('vendor_auto_quote_send',{p_vendor:vendor.id,p_request:rid,p:{total_xcd:b.querySelector('.au-qtot').value,deposit_xcd:b.querySelector('.au-qdep').value||0,note:b.querySelector('.au-qnote').value}},'Quote sent');
   b.querySelector('[data-au-decline]').onclick=()=>act('vendor_auto_decline',{p_vendor:vendor.id,p_request:rid,p_reason:b.querySelector('.au-rmsg').value||null},'Request declined');
  });
 }
 function bindFit(fits){
  if(!fits)return;
  fits.querySelectorAll('[data-fit]').forEach(r=>{
   const mk=r.querySelector('.au-fmk'), md=r.querySelector('.au-fmd');
   mk.onchange=()=>{md.innerHTML=modelOpts(mk.value,null)};
   r.querySelector('[data-au-fdel]').onclick=()=>r.remove();
  });
 }
 (async()=>{await load();draw()})();
}
C.automotiveStudio={mount};
})();

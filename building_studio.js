// v1.29 Building Supplies tools: starter category tiles, units, cut-to-length, price breaks, trade accounts,
// yard pickup, heavy-item delivery fee, calculators, quotes inbox, insights.
(function(){
const C=window.CC||(window.CC={});
const TZ='America/Grenada';
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const when=d=>{try{return new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})}catch(e){return ''}};
const UNITS=[['each','Each'],['bag','Bag'],['sheet','Sheet'],['length','Length'],['ft','Foot'],['m','Metre'],['cu_yd','Cubic yard'],['ton','Ton']];

function mount(el,ctx){
 const sb=ctx.sb, vendor=ctx.vendor; let data=null, quotes=null, msg=null;
 const say=(t,ok)=>{msg={t,ok:!!ok}; draw()};
 const call=async(fn,args)=>{const r=await sb.rpc(fn,args); if(r.error)throw new Error(r.error.message||'Request failed'); return r.data};

 async function load(){
  try{data=await call('vendor_building_setup',{p_vendor:vendor.id})}catch(e){data={is_building_supplies:false,error:e.message}}
  if(data&&data.is_building_supplies){try{quotes=await call('vendor_building_quotes',{p_vendor:vendor.id})}catch(e){quotes={error:e.message}}}
 }

 function draw(){
  if(!data||!data.is_building_supplies){el.innerHTML='';return}
  const rules=data.pickup||{}, ed=!!data.can_edit;
  const days=[0,1,2,3,4,5,6].map(d=>'<label class="bs-d"><input type="checkbox" data-day="'+d+'"'+((rules.days||[1,2,3,4,5,6]).map(Number).includes(d)?' checked':'')+'> '+['Sun','Mon','Tue','Wed','Thu','Fri','Sat'][d]+'</label>').join(' ');
  el.innerHTML=`<h3 class="sfs-h">Building Supplies tools</h3>
   ${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   <div class="bss-box"><h4>Category tiles</h4>
    <p class="muted">Starter tiles: Cement and Blocks, Lumber, Steel, Roofing, Plumbing, Electrical, Paint, Tools, Hardware. Existing names are kept.</p>
    <p><button type="button" class="btn" id="bs-starter" ${ed?'':'disabled'}>Add starter tiles</button></p>
    ${(data.sections||[]).length?'<p>'+data.sections.map(a=>esc(a.name)).join(' · ')+'</p>':''}
   </div>
   <div class="bss-box"><h4>Yard pickup times</h4>
    <p class="muted">Off until you switch it on. Once on, customers choose a slot. Heavy items use the same slots.</p>
    <label class="chk"><input type="checkbox" id="bs-en" ${rules.enabled?'checked':''} ${ed?'':'disabled'}> Customers must choose a yard pickup slot</label>
    <div class="bs-days">${days}</div>
    <label>Opens <input id="bs-op" type="time" value="${esc((rules.opens||'08:00').slice(0,5))}" ${ed?'':'disabled'}></label>
    <label>Closes <input id="bs-cl" type="time" value="${esc((rules.closes||'16:00').slice(0,5))}" ${ed?'':'disabled'}></label>
    <label>Slot length <select id="bs-mins" ${ed?'':'disabled'}>${[15,30,60].map(n=>'<option value="'+n+'"'+(Number(rules.slot_minutes||30)===n?' selected':'')+'>'+n+' minutes</option>').join('')}</select></label>
    <label>Orders per slot <input id="bs-cap" type="number" min="1" max="50" value="${esc(rules.capacity||5)}" ${ed?'':'disabled'}></label>
    <label>Book ahead (days) <input id="bs-ah" type="number" min="1" max="30" value="${esc(rules.book_ahead_days||7)}" ${ed?'':'disabled'}></label>
    <label>Cut-off (minutes before the slot) <input id="bs-cut" type="number" min="0" max="1440" value="${esc(rules.cutoff_minutes||60)}" ${ed?'':'disabled'}></label>
    <p><button type="button" class="btn" id="bs-rules-save" ${ed?'':'disabled'}>Save pickup times</button></p>
   </div>
   <div class="bss-box"><h4>Heavy-item delivery fee</h4>
    <p class="muted">Off by default. Platform delivery is still coming soon, so this fee is not charged until delivery is switched on. You can set a flat fee, or fees by vehicle size (pickup, van, truck).</p>
    <label class="chk"><input type="checkbox" id="bs-hden" ${data.heavy_delivery_enabled?'checked':''} ${ed?'':'disabled'}> Charge a heavy-item delivery fee when delivery is available</label>
    <label>Basis <select id="bs-hdbasis" ${ed?'':'disabled'}><option value="flat"${(data.heavy_delivery_basis||'flat')==='flat'?' selected':''}>Flat fee</option><option value="vehicle"${data.heavy_delivery_basis==='vehicle'?' selected':''}>By vehicle size</option><option value="weight"${data.heavy_delivery_basis==='weight'?' selected':''}>By weight</option></select></label>
    <label>Flat fee (EC$) <input id="bs-hdfee" type="number" min="0" step="0.01" value="${esc(data.heavy_delivery_fee_xcd||0)}" ${ed?'':'disabled'}></label>
    <label>Pickup truck (EC$) <input id="bs-v-pickup" type="number" min="0" step="0.01" value="${esc((data.heavy_vehicle_fees||{}).pickup||'')}" ${ed?'':'disabled'}></label>
    <label>Van (EC$) <input id="bs-v-van" type="number" min="0" step="0.01" value="${esc((data.heavy_vehicle_fees||{}).van||'')}" ${ed?'':'disabled'}></label>
    <label>Truck (EC$) <input id="bs-v-truck" type="number" min="0" step="0.01" value="${esc((data.heavy_vehicle_fees||{}).truck||'')}" ${ed?'':'disabled'}></label>
    <p><button type="button" class="btn ghost" id="bs-hd-save" ${ed?'':'disabled'}>Save delivery fee</button></p>
   </div>
   <div class="bss-box"><h4>Items</h4>
    <p class="muted">Sell unit, cut-to-length (price per foot or metre), bulk price breaks, a trade price, heavy-item flag, optional specs (grade, gauge, dimensions) and stock shown on the shop. The shelf price itself is still set in Products.</p>
    <div class="bss-prods">${(data.products||[]).map(p=>prodRow(p,ed)).join('')||'<p class="muted">No items yet.</p>'}</div>
   </div>
   <div class="bss-box"><h4>Trade accounts</h4>
    <p class="muted">You approve or remove trade customers. Pricing is a separate trade price on each product that has one — no percentage and no credit. Trade customers still pay by card or on pickup.</p>
    ${(data.trade_accounts||[]).map(t=>'<p><b>'+esc(t.name||t.email||t.customer_id)+'</b> · '+esc(t.status)+' '+(ed?'<button type="button" class="btn ghost" data-bs-tr="'+esc(t.customer_id)+'" data-bs-st="'+(t.status==='approved'?'removed':'approved')+'">'+(t.status==='approved'?'Remove':'Approve')+'</button>':'')+'</p>').join('')||'<p class="muted">No trade requests yet.</p>'}
   </div>
   <div class="bss-box"><h4>Calculators</h4>
    <p class="muted">Link each calculator to a product it should suggest, and adjust the assumptions. Results on the shop are clearly marked as estimates. Defaults: 1.125 blocks per sq ft and 5% wastage; 6 bags of cement per cubic yard and 5% wastage; 350 sq ft per gallon of paint and 10% wastage.</p>
    <label>Blocks product id <input id="bs-cb-pid" value="${esc((data.calc_blocks||{}).product_id||'')}" ${ed?'':'disabled'}></label>
    <label>Blocks per sq ft <input id="bs-cb-bps" value="${esc((data.calc_blocks||{}).blocks_per_sqft||'1.125')}" ${ed?'':'disabled'}></label>
    <label>Blocks wastage % <input id="bs-cb-w" value="${esc((data.calc_blocks||{}).wastage_pct||'5')}" ${ed?'':'disabled'}></label>
    <label>Cement product id <input id="bs-cc-pid" value="${esc((data.calc_cement||{}).product_id||'')}" ${ed?'':'disabled'}></label>
    <label>Bags per cu yd <input id="bs-cc-bags" value="${esc((data.calc_cement||{}).bags_per_cu_yd||'6')}" ${ed?'':'disabled'}></label>
    <label>Cement wastage % <input id="bs-cc-w" value="${esc((data.calc_cement||{}).wastage_pct||'5')}" ${ed?'':'disabled'}></label>
    <label>Paint product id <input id="bs-cp-pid" value="${esc((data.calc_paint||{}).product_id||'')}" ${ed?'':'disabled'}></label>
    <label>Sq ft per gallon <input id="bs-cp-cov" value="${esc((data.calc_paint||{}).sqft_per_gallon||'350')}" ${ed?'':'disabled'}></label>
    <label>Paint wastage % <input id="bs-cp-w" value="${esc((data.calc_paint||{}).wastage_pct||'10')}" ${ed?'':'disabled'}></label>
    <p><button type="button" class="btn ghost" id="bs-calc-save" ${ed?'':'disabled'}>Save calculator settings</button></p>
   </div>
   <div class="bss-box"><h4>Quotes</h4>
    <p class="muted">Customers send a materials list as a quote request. You send prices; they accept and place the order at those prices.</p>
    ${quoteBoard(quotes,ed)}
   </div>
   <div class="bss-box" id="bs-ins"><h4>Insights</h4><p class="muted">Last 30 days: sales by category, average order, quote conversion, trade versus retail.</p><p><button type="button" class="btn ghost" id="bs-ins-go">Load insights</button></p><div id="bs-ins-out"></div></div>`;
  bind();
 }

 function prodRow(p,ed){
  const units=UNITS.map(([v,l])=>'<option value="'+v+'"'+(p.sell_unit===v?' selected':'')+'>'+l+'</option>').join('');
  const br=(p.breaks||[]).map(b=>b.min_qty+':'+b.unit_price_xcd).join(', ');
  return `<details class="bss-prod" data-id="${esc(p.id)}"><summary><b>${esc(p.name)}</b> <small>${esc(p.sell_unit||'each')}${p.cut_to_length?' · cut to length':''}${p.is_heavy?' · heavy':''}</small></summary>
   <label>Sell unit <select data-f="sell_unit" ${ed?'':'disabled'}>${units}</select></label>
   <label class="chk"><input type="checkbox" data-f="cut_to_length" ${p.cut_to_length?'checked':''} ${ed?'':'disabled'}> Cut to length</label>
   <label>Price per foot / metre <input data-f="price_per_foot" value="${esc(p.price_per_foot||'')}" placeholder="uses shelf price if blank" ${ed?'':'disabled'}></label>
   <label>Min length <input data-f="length_min" value="${esc(p.length_min||'')}" ${ed?'':'disabled'}></label>
   <label>Step <input data-f="length_step" value="${esc(p.length_step||'')}" ${ed?'':'disabled'}></label>
   <label>Max length <input data-f="length_max" value="${esc(p.length_max||'')}" ${ed?'':'disabled'}></label>
   <label class="chk"><input type="checkbox" data-f="is_heavy" ${p.is_heavy?'checked':''} ${ed?'':'disabled'}> Heavy item</label>
   <label>Grade (optional) <input data-f="spec_grade" maxlength="40" value="${esc(p.spec_grade||'')}" ${ed?'':'disabled'}></label>
   <label>Gauge (optional) <input data-f="spec_gauge" maxlength="40" value="${esc(p.spec_gauge||'')}" ${ed?'':'disabled'}></label>
   <label>Length <input data-f="spec_length" value="${esc(p.spec_length||'')}" ${ed?'':'disabled'}></label>
   <label>Width <input data-f="spec_width" value="${esc(p.spec_width||'')}" ${ed?'':'disabled'}></label>
   <label>Thickness <input data-f="spec_thickness" value="${esc(p.spec_thickness||'')}" ${ed?'':'disabled'}></label>
   <label>Stock on the shop <select data-f="stock_display" ${ed?'':'disabled'}><option value="hidden"${(p.stock_display||'hidden')==='hidden'?' selected':''}>Hidden</option><option value="exact"${p.stock_display==='exact'?' selected':''}>Exact amount</option><option value="level"${p.stock_display==='level'?' selected':''}>In stock / Low / Sold out</option></select></label>
   <label>Trade price (optional) <input data-f="trade_price_xcd" value="${esc(p.trade_price_xcd||'')}" ${ed?'':'disabled'}></label>
   <label>Price breaks (min qty:price, comma-separated) <input data-f="breaks" value="${esc(br)}" placeholder="50:2.40, 200:2.10" ${ed?'':'disabled'}></label>
   <p><button type="button" class="btn ghost bs-psave" ${ed?'':'disabled'}>Save item</button></p></details>`;
 }

 function quoteBoard(q,ed){
  const list=(q&&q.quotes)||[];
  if(!list.length)return '<p class="muted">No quote requests yet.</p>';
  return list.map(x=>{
   const lines=(x.lines||[]).map(l=>esc(l.name)+' ×'+l.qty+(l.length?' @ '+l.length:'')+(l.unit_price_xcd!=null?' @ EC$'+l.unit_price_xcd:'')).join('; ');
   return '<div class="bss-q" data-qid="'+esc(x.id)+'"><p><b>'+esc(x.customer_name||'')+'</b> · '+esc(x.status)+(x.total_xcd!=null?' · EC$'+x.total_xcd:'')+'</p><p class="muted">'+esc(x.details||'')+' '+esc(lines)+'</p>'
    +(ed&&(x.status==='requested'||x.status==='open')?'<label>Lines as qty@price (one product per line, product already on the request) <textarea data-q-lines>'+(x.lines||[]).map(l=>l.product_id+' '+l.qty+' '+(l.unit_price_xcd||'')+(l.length?' L'+l.length:'')).join('\\n')+'</textarea></label><p><button type="button" class="btn ghost bs-qsend">Send quote</button></p>':'')+'</div>';
  }).join('');
 }

 function val(row,f){const n=row.querySelector('[data-f="'+f+'"]'); if(!n)return ''; return n.type==='checkbox'?n.checked:n.value}
 function bind(){
  const go=async(fn)=>{try{await fn(); if(ctx.onChange)await ctx.onChange(); await load(); say('Saved',true)}catch(e){say(e.message||'Could not save',false)}};
  const st=el.querySelector('#bs-starter'); if(st)st.onclick=()=>go(()=>call('vendor_building_starter',{p_vendor:vendor.id}));
  const rs=el.querySelector('#bs-rules-save'); if(rs)rs.onclick=()=>go(()=>{
   const days=[...el.querySelectorAll('[data-day]:checked')].map(x=>Number(x.getAttribute('data-day')));
   return call('vendor_pickup_rules_save',{p_vendor:vendor.id,p:{enabled:el.querySelector('#bs-en').checked,days,opens:el.querySelector('#bs-op').value,closes:el.querySelector('#bs-cl').value,slot_minutes:el.querySelector('#bs-mins').value,capacity:el.querySelector('#bs-cap').value,book_ahead_days:el.querySelector('#bs-ah').value,cutoff_minutes:el.querySelector('#bs-cut').value}});
  });
  const hd=el.querySelector('#bs-hd-save'); if(hd)hd.onclick=()=>go(()=>call('vendor_building_settings_save',{p_vendor:vendor.id,p:{heavy_delivery_enabled:el.querySelector('#bs-hden').checked,heavy_delivery_fee_xcd:el.querySelector('#bs-hdfee').value,heavy_delivery_basis:el.querySelector('#bs-hdbasis').value,heavy_vehicle_fees:{pickup:el.querySelector('#bs-v-pickup').value,van:el.querySelector('#bs-v-van').value,truck:el.querySelector('#bs-v-truck').value}}}));
  const cs=el.querySelector('#bs-calc-save'); if(cs)cs.onclick=()=>go(()=>call('vendor_building_settings_save',{p_vendor:vendor.id,p:{calc_blocks:{product_id:el.querySelector('#bs-cb-pid').value,blocks_per_sqft:el.querySelector('#bs-cb-bps').value,wastage_pct:el.querySelector('#bs-cb-w').value},calc_cement:{product_id:el.querySelector('#bs-cc-pid').value,bags_per_cu_yd:el.querySelector('#bs-cc-bags').value,wastage_pct:el.querySelector('#bs-cc-w').value},calc_paint:{product_id:el.querySelector('#bs-cp-pid').value,sqft_per_gallon:el.querySelector('#bs-cp-cov').value,wastage_pct:el.querySelector('#bs-cp-w').value}}}));
  el.querySelectorAll('.bs-psave').forEach(b=>b.onclick=()=>go(async()=>{
   const row=b.closest('[data-id]'); const id=row.getAttribute('data-id');
   const p={}; ['sell_unit','cut_to_length','price_per_foot','length_min','length_step','length_max','is_heavy','spec_grade','spec_gauge','spec_length','spec_width','spec_thickness','stock_display'].forEach(f=>p[f]=val(row,f));
   await call('vendor_building_product_save',{p_vendor:vendor.id,p_product:id,p});
   const tp=val(row,'trade_price_xcd');
   await call('vendor_trade_price_save',{p_vendor:vendor.id,p_product:id,p_price:tp===''?null:Number(tp)});
   const br=String(val(row,'breaks')||'').split(',').map(s=>s.trim()).filter(Boolean).map(s=>{const[a,c]=s.split(':');return {min_qty:Number(a),unit_price_xcd:Number(c)}});
   await call('vendor_price_breaks_save',{p_vendor:vendor.id,p_product:id,p_breaks:br});
  }));
  el.querySelectorAll('[data-bs-tr]').forEach(b=>b.onclick=()=>go(()=>call('vendor_trade_account_set',{p_vendor:vendor.id,p_customer:b.getAttribute('data-bs-tr'),p_status:b.getAttribute('data-bs-st')})));
  el.querySelectorAll('.bs-qsend').forEach(b=>b.onclick=()=>go(async()=>{
   const box=b.closest('[data-qid]'); const raw=box.querySelector('[data-q-lines]').value||'';
   const lines=raw.split(/\n/).map(s=>s.trim()).filter(Boolean).map(s=>{const p=s.split(/\s+/); return {product_id:p[0],qty:Number(p[1]||1),unit_price_xcd:Number(p[2]||0),length:(p[3]&&p[3][0]==='L')?Number(p[3].slice(1)):null}});
   await call('vendor_building_quote_send',{p_quote:box.getAttribute('data-qid'),p_lines:lines});
  }));
  const ig=el.querySelector('#bs-ins-go'); if(ig)ig.onclick=async()=>{
   const out=el.querySelector('#bs-ins-out'); out.textContent='Loading…';
   try{const d=await call('vendor_building_insights',{p_vendor:vendor.id,p_days:30});
    out.innerHTML='<p>Orders '+esc(d.orders)+' · Sales EC$'+esc(d.sales_xcd)+' · Average EC$'+esc(d.avg_order_xcd)+'</p><p>Trade '+esc(d.trade_orders)+' · Retail '+esc(d.retail_orders)+'</p><p>Quotes requested '+esc(d.quotes_requested)+' · accepted '+esc(d.quotes_accepted)+'</p>'+(d.by_section||[]).map(s=>'<p>'+esc(s.section)+': EC$'+esc(s.sales_xcd)+'</p>').join('');
   }catch(e){out.textContent=e.message||'Could not load'}
  };
 }

 load().then(draw);
}
C.buildingStudio={mount};
})();

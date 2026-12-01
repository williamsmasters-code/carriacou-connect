// v1.28 Food Store tools (foodstore_studio.js): starter aisles, product settings (by weight, pack, local, best-by,
// stock display, chilled/frozen, max per order), pickup slots, multi-buy deals, packing board, insights.
(function(){
const C=window.CC||(window.CC={});
const TZ='America/Grenada';
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const when=d=>{try{return new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})}catch(e){return ''}};

function mount(el,ctx){
 const sb=ctx.sb, vendor=ctx.vendor, can=ctx.can; let data=null, pack=null, msg=null;
 const say=(t,ok)=>{msg={t,ok:!!ok}; draw()};
 const call=async(fn,args)=>{const r=await sb.rpc(fn,args); if(r.error)throw new Error(r.error.message||'Request failed'); return r.data};

 async function load(){
  try{data=await call('vendor_foodstore_setup',{p_vendor:vendor.id})}catch(e){data={is_food_store:false,error:e.message}}
  if(data&&data.is_food_store&&data.can_pack){try{pack=await call('vendor_packing_board',{p_vendor:vendor.id})}catch(e){pack={error:e.message}}}
 }

 function draw(){
  if(!data||!data.is_food_store){el.innerHTML='';return}
  const rules=data.pickup||{};
  const days=[0,1,2,3,4,5,6].map((d,i)=>'<label class="fs-d"><input type="checkbox" data-day="'+d+'"'+((rules.days||[1,2,3,4,5,6]).map(Number).includes(d)?' checked':'')+'> '+['Sun','Mon','Tue','Wed','Thu','Fri','Sat'][d]+'</label>').join(' ');
  el.innerHTML=`<h3 class="sfs-h">Food Store tools</h3>
   ${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   <div class="fss-box"><h4>Aisles</h4>
    <p class="muted">Starter aisles: Produce, Meat and Fish, Dairy, Bakery, Dry Goods, Drinks, Household. Existing names are kept.</p>
    <p><button type="button" class="btn" id="fs-starter" ${data.can_edit?'':'disabled'}>Add starter aisles</button></p>
    ${(data.aisles||[]).length?'<p>'+data.aisles.map(a=>esc(a.name)).join(' · ')+'</p>':''}
   </div>
   <div class="fss-box"><h4>By-weight prices</h4>
    <label>Shop limit if a packed amount is heavier than estimated (%)
     <input id="fs-pct" type="number" min="0" max="100" step="1" value="${esc(data.max_weight_increase_pct||10)}" ${data.can_edit?'':'disabled'}></label>
    <p class="muted">Default 10%. A heavier pack cannot go over this. Any extra on a card order is paid on pickup. Decreases are refunded.</p>
    <p><button type="button" class="btn ghost" id="fs-pct-save" ${data.can_edit?'':'disabled'}>Save limit</button></p>
   </div>
   <div class="fss-box"><h4>Pickup times</h4>
    <label class="chk"><input type="checkbox" id="fs-en" ${rules.enabled?'checked':''} ${data.can_edit?'':'disabled'}> Customers must choose a pickup slot (off until you switch it on)</label>
    <div class="fs-days">${days}</div>
    <label>Opens <input id="fs-op" type="time" value="${esc((rules.opens||'08:00').slice(0,5))}" ${data.can_edit?'':'disabled'}></label>
    <label>Closes <input id="fs-cl" type="time" value="${esc((rules.closes||'16:00').slice(0,5))}" ${data.can_edit?'':'disabled'}></label>
    <label>Slot length <select id="fs-mins" ${data.can_edit?'':'disabled'}>${[15,30,60].map(n=>'<option value="'+n+'"'+(Number(rules.slot_minutes||30)===n?' selected':'')+'>'+n+' minutes</option>').join('')}</select></label>
    <label>Orders per slot <input id="fs-cap" type="number" min="1" max="50" value="${esc(rules.capacity||5)}" ${data.can_edit?'':'disabled'}></label>
    <label>Book ahead (days) <input id="fs-ah" type="number" min="1" max="30" value="${esc(rules.book_ahead_days||7)}" ${data.can_edit?'':'disabled'}></label>
    <label>Cut-off (minutes before the slot) <input id="fs-cut" type="number" min="0" max="1440" value="${esc(rules.cutoff_minutes||60)}" ${data.can_edit?'':'disabled'}></label>
    <p><button type="button" class="btn" id="fs-rules-save" ${data.can_edit?'':'disabled'}>Save pickup times</button></p>
   </div>
   <div class="fss-box"><h4>Items</h4>
    <p class="muted">Sell by the item or by weight, pack label, local / chilled / frozen, an optional best-by date, stock shown on the shop, and a limit per order. Price itself is still set in Products.</p>
    <div class="fss-prods">${(data.products||[]).map(p=>prodRow(p,data.can_edit)).join('')||'<p class="muted">No items yet.</p>'}</div>
   </div>
   <div class="fss-box"><h4>Multi-buy deals</h4>
    <p class="muted">For items sold by the unit, not by weight: “3 for EC$10” or “buy 2 get 1 free”. Combo deals stay in Deals and specials.</p>
    ${(data.multibuys||[]).map(d=>'<p><b>'+esc(d.name)+'</b> '+(d.active?'on':'off')+' · '+(Number(d.slots&&d.slots[0]&&d.slots[0].get_qty)?'buy '+(d.slots[0].qty)+' get '+d.slots[0].get_qty+' free':' '+d.slots[0].qty+' for EC$'+d.price_xcd)+'</p>').join('')}
    ${data.can_edit?mbForm():''}
   </div>
   <div class="fss-box"><h4>Packing</h4>
    <p class="muted">There are no substitutes. If something is out at packing, it is taken off the order and the customer gets an in-app notice so you can contact them.</p>
    ${packBoard(pack,data.can_pack)}
   </div>
   <div class="fss-box" id="fs-ins"><h4>Insights</h4><p class="muted">Last 30 days, from packed and placed orders.</p><p><button type="button" class="btn ghost" id="fs-ins-go">Load insights</button></p><div id="fs-ins-out"></div></div>`;
  bind();
 }

 function prodRow(p,ed){
  return `<details class="fss-prod" data-id="${esc(p.id)}"><summary><b>${esc(p.name)}</b> <small>${p.sell_mode==='weight'?'by '+(p.weight_unit||'lb'):'each'}${p.pack_label?' · '+esc(p.pack_label):''}</small></summary>
   <label>Sell <select data-f="sell_mode" ${ed?'':'disabled'}><option value="each"${p.sell_mode!=='weight'?' selected':''}>By the item</option><option value="weight"${p.sell_mode==='weight'?' selected':''}>By weight</option></select></label>
   <label>Unit <select data-f="weight_unit" ${ed?'':'disabled'}><option value="lb"${(p.weight_unit||'lb')==='lb'?' selected':''}>lb</option><option value="kg"${p.weight_unit==='kg'?' selected':''}>kg</option></select></label>
   <label>Step <input data-f="weight_step" value="${esc(p.weight_step||'')}" ${ed?'':'disabled'}></label>
   <label>Min <input data-f="weight_min" value="${esc(p.weight_min||'')}" ${ed?'':'disabled'}></label>
   <label>Max <input data-f="weight_max" value="${esc(p.weight_max||'')}" ${ed?'':'disabled'}></label>
   <label>This item's weight-increase cap (%) <input data-f="max_weight_increase_pct" value="${esc(p.max_weight_increase_pct||'')}" placeholder="shop default" ${ed?'':'disabled'}></label>
   <label>Pack label <input data-f="pack_label" maxlength="40" value="${esc(p.pack_label||'')}" ${ed?'':'disabled'}></label>
   <label>Best by (optional) <input data-f="best_by_date" type="date" value="${esc(p.best_by_date||'')}" ${ed?'':'disabled'}></label>
   <label>Stock on the shop <select data-f="stock_display" ${ed?'':'disabled'}><option value="hidden"${(p.stock_display||'hidden')==='hidden'?' selected':''}>Hidden</option><option value="exact"${p.stock_display==='exact'?' selected':''}>Exact amount</option><option value="level"${p.stock_display==='level'?' selected':''}>In stock / Low / Sold out</option></select></label>
   <label>Max per order <input data-f="max_per_order" value="${esc(p.max_per_order||'')}" ${ed?'':'disabled'}></label>
   <label class="chk"><input type="checkbox" data-f="is_local" ${p.is_local?'checked':''} ${ed?'':'disabled'}> Local</label>
   <label class="chk"><input type="checkbox" data-f="is_chilled" ${p.is_chilled?'checked':''} ${ed?'':'disabled'}> Chilled</label>
   <label class="chk"><input type="checkbox" data-f="is_frozen" ${p.is_frozen?'checked':''} ${ed?'':'disabled'}> Frozen</label>
   <p><button type="button" class="btn ghost fs-psave" ${ed?'':'disabled'}>Save item</button></p></details>`;
 }
 function val(root,f){const i=root.querySelector('[data-f="'+f+'"]'); if(!i)return null; if(i.type==='checkbox')return i.checked; return i.value}
 function mbForm(){
  const opts=(data.products||[]).filter(p=>p.sell_mode!=='weight').map(p=>'<option value="'+esc(p.id)+'">'+esc(p.name)+'</option>').join('');
  return `<form id="fs-mb"><label>Name <input name="name" required maxlength="60"></label>
    <label>Buy <input name="qty" type="number" min="1" max="20" value="3"></label>
    <label>Get free (0 for “X for a price”) <input name="get_qty" type="number" min="0" max="20" value="0"></label>
    <label>Pack price (EC$) <input name="price_xcd" type="number" min="0" step="0.01" value="10"></label>
    <label>Items <select name="pids" multiple size="6">${opts}</select></label>
    <p><button type="submit" class="btn">Save multi-buy</button></p></form>`;
 }
 function packBoard(P,can){
  if(!P||P.error)return '<p class="muted">'+(P&&P.error?esc(P.error):'No open orders to pack.')+'</p>';
  const os=P.orders||[]; if(!os.length)return '<p class="muted">No open orders to pack.</p>';
  return os.map(o=>`<article class="fss-ord" data-oid="${esc(o.id)}"><h5>${esc(o.order_number)} · ${esc(o.status)}${o.pickup_slot_start?' · '+esc(when(o.pickup_slot_start)):''}</h5>
    <p class="muted">${esc(o.contact_name||'')} ${esc(o.contact_phone||'')} · ${esc(o.fulfilment)} · total EC$${esc(o.total_xcd)}${Number(o.packing_due_xcd)>0?' · due on pickup EC$'+esc(o.packing_due_xcd):''}</p>
    ${(o.items||[]).map(i=>`<div class="fss-line" data-iid="${esc(i.id)}">
      <b>${esc(i.name)}</b> ${i.ordered_weight!=null?('<span>ordered '+esc(i.ordered_weight)+' '+(i.weight_unit||'lb')+' (est. EC$'+esc(i.line_total_xcd)+')</span><label>Packed <input class="fs-pw" value="'+(i.packed_weight||i.ordered_weight||'')+'"> '+(i.weight_unit||'lb')+'</label>'):('<span>qty '+esc(i.qty)+' · EC$'+esc(i.line_total_xcd)+'</span>')}
      <label class="chk"><input type="checkbox" class="fs-out"> Out of stock</label>
      <label>Note <input class="fs-pn" maxlength="200" value="${esc(i.packing_note||'')}"></label>
    </div>`).join('')}
    <p><button type="button" class="btn fs-pack" ${can?'':'disabled'}>Save packing</button></p></article>`).join('');
 }

 function bind(){
  const st=el.querySelector('#fs-starter'); if(st)st.onclick=async()=>{try{const r=await call('vendor_foodstore_starter',{p_vendor:vendor.id,p:{}}); say('Added '+(r.aisles_added||0)+' aisle'+(r.aisles_added===1?'':'s')+'.',true); await load(); if(ctx.onChange)await ctx.onChange(); draw()}catch(e){say(e.message)}};
  const ps=el.querySelector('#fs-pct-save'); if(ps)ps.onclick=async()=>{try{await call('vendor_foodstore_settings_save',{p_vendor:vendor.id,p:{max_weight_increase_pct:Number(el.querySelector('#fs-pct').value)}}); say('Saved the shop limit.',true); await load(); draw()}catch(e){say(e.message)}};
  const rs=el.querySelector('#fs-rules-save'); if(rs)rs.onclick=async()=>{
   try{const days=[...el.querySelectorAll('[data-day]:checked')].map(i=>Number(i.getAttribute('data-day')));
    await call('vendor_pickup_rules_save',{p_vendor:vendor.id,p:{enabled:el.querySelector('#fs-en').checked,days,opens:el.querySelector('#fs-op').value,closes:el.querySelector('#fs-cl').value,slot_minutes:Number(el.querySelector('#fs-mins').value),capacity:Number(el.querySelector('#fs-cap').value),book_ahead_days:Number(el.querySelector('#fs-ah').value),cutoff_minutes:Number(el.querySelector('#fs-cut').value)}});
    say('Saved pickup times.',true); await load(); draw()}catch(e){say(e.message)}};
  el.querySelectorAll('.fs-psave').forEach(b=>b.onclick=async()=>{
   const row=b.closest('.fss-prod'); const p={}; ['sell_mode','weight_unit','weight_step','weight_min','weight_max','max_weight_increase_pct','pack_label','best_by_date','stock_display','max_per_order','is_local','is_chilled','is_frozen'].forEach(k=>p[k]=val(row,k));
   try{await call('vendor_foodstore_product_save',{p_vendor:vendor.id,p_product:row.getAttribute('data-id'),p}); say('Saved '+row.querySelector('summary b').textContent+'.',true); await load(); draw()}catch(e){say(e.message)}});
  const mb=el.querySelector('#fs-mb'); if(mb)mb.onsubmit=async ev=>{ev.preventDefault();
   const pids=[...mb.pids.selectedOptions].map(o=>o.value);
   try{await call('vendor_multibuy_save',{p_vendor:vendor.id,p:{name:mb.name.value,qty:Number(mb.qty.value),get_qty:Number(mb.get_qty.value),price_xcd:Number(mb.price_xcd.value),product_ids:pids}}); say('Saved the multi-buy.',true); await load(); draw()}catch(e){say(e.message)}};
  el.querySelectorAll('.fs-pack').forEach(b=>b.onclick=async()=>{
   const art=b.closest('.fss-ord'); const items=[...art.querySelectorAll('.fss-line')].map(r=>({id:r.getAttribute('data-iid'),status:r.querySelector('.fs-out').checked?'out':'packed',packed_weight:r.querySelector('.fs-pw')?r.querySelector('.fs-pw').value:null,note:r.querySelector('.fs-pn').value||null}));
   try{pack=await call('vendor_packing_update',{p_vendor:vendor.id,p_order:art.getAttribute('data-oid'),p_items:items}); say('Packing saved. If something was out, the customer was notified in-app.',true); await load(); draw()}catch(e){say(e.message)}});
  const ig=el.querySelector('#fs-ins-go'); if(ig)ig.onclick=async()=>{try{const r=await call('vendor_foodstore_insights',{p_vendor:vendor.id,p_days:30}); const out=el.querySelector('#fs-ins-out');
    out.innerHTML='<p>'+esc(r.orders)+' orders · '+esc(r.weight_lines)+' by-weight lines · '+esc(r.packed_out)+' packed out · due on pickup EC$'+esc(r.packing_due_xcd)+'</p><ul>'+(r.top_products||[]).map(p=>'<li>'+esc(p.name)+' × '+esc(p.qty)+' · EC$'+esc(p.total_xcd)+'</li>').join('')+'</ul>'}catch(e){say(e.message)}};
 }

 load().then(draw);
}
C.foodstoreStudio={mount};
})();

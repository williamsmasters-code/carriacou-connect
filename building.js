// v1.29 Building Supplies template (Phase 6), customer side. Runs on top of the tiles storefront:
// unit prices, cut-to-length, bulk breaks, specs, stock, calculators, materials lists and quote requests,
// trade prices, yard pickup at checkout. Delivery fee is shown only if the shop has turned it on (platform delivery is still coming soon).
(function(){
const C=window.CC||(window.CC={});
const TZ='America/Grenada';
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const when=d=>{try{return new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})}catch(e){return ''}};
const money=n=> (C.xcd?C.xcd(n):('EC$'+Number(n).toFixed(2)));
const unitLabel=u=>({each:'each',bag:'bag',sheet:'sheet',length:'length',ft:'ft',m:'m',cu_yd:'cu yd',ton:'ton'}[u]||u||'each');

function badges(x){
 const a=[];
 if(x.cut_to_length)a.push('<span class="bs-badge">Cut to length</span>');
 if(x.is_heavy)a.push('<span class="bs-badge bs-heavy">Heavy</span>');
 if(x.spec_grade)a.push('<span class="bs-badge">Grade '+esc(x.spec_grade)+'</span>');
 if(x.spec_gauge)a.push('<span class="bs-badge">Gauge '+esc(x.spec_gauge)+'</span>');
 const dims=[x.spec_length,x.spec_width,x.spec_thickness].filter(v=>v!=null&&v!=='');
 if(dims.length)a.push('<span class="bs-badge">'+esc(dims.join(' × '))+'</span>');
 if(x.stock_level==='sold_out')a.push('<span class="bs-badge bs-out">Sold out</span>');
 else if(x.stock_level==='low')a.push('<span class="bs-badge bs-low">Low stock</span>');
 else if(x.stock_level==='in_stock')a.push('<span class="bs-badge bs-in">In stock</span>');
 else if(x.stock_qty!=null)a.push('<span class="bs-badge">'+esc(String(x.stock_qty))+' in stock</span>');
 if(x.breaks&&x.breaks.length)a.push('<span class="bs-badge bs-brk">Buy '+esc(String(x.breaks[0].min_qty))+' or more: '+esc(money(x.breaks[0].unit_price_xcd))+'</span>');
 return a.length?'<p class="bs-badges">'+a.join(' ')+'</p>':'';
}
function perPrice(x){
 const trade=x.trade_price_xcd!=null?Number(x.trade_price_xcd):null;
 const px=trade!=null?trade:Number(x.cut_to_length?(x.price_per_foot!=null?x.price_per_foot:x.price_xcd):x.price_xcd);
 const u=x.cut_to_length?(x.sell_unit==='m'?'m':'ft'):unitLabel(x.sell_unit);
 return {px,u,trade:trade!=null};
}

async function enhance(el,ctx,opts){
 const shop=ctx.shop; if(!shop||!shop.id)return;
 let page=null, lists=[];
 try{const sb=ctx.sb||(C.client&&await C.client()); if(!sb)return;
  const r=await sb.rpc('building_page',{p_vendor:shop.id});
  if(r.error||!r.data||!r.data.is_building_supplies)return;
  page=r.data;
  try{const u=await sb.auth.getUser(); if(u&&u.data&&u.data.user){
    const l=await sb.rpc('my_shopping_lists'); if(!l.error)lists=l.data||[];
  }}catch(e){}
 }catch(e){return}
 const H=ctx.helpers||C, prods=page.products||{};
 const root=el.querySelector('.sf')||el;
 root.classList.add('sf-building-supplies');
 const chips=el.querySelector('.sf-chips');
 if(chips){chips.classList.add('bs-cats'); chips.setAttribute('aria-label','Categories')}
 Object.keys(prods).forEach(id=>{
  const x=prods[id], art=el.querySelector('#sf-item-'+CSS.escape(String(id).replace(/[^a-z0-9-]/gi,'')))||(el.querySelector('[data-add="'+CSS.escape(id)+'"]')&&el.querySelector('[data-add="'+CSS.escape(id)+'"]').closest('.sf-item'));
  if(!art||!x)return;
  const txt=art.querySelector('.sf-txt'); if(txt&&!art.querySelector('.bs-badges'))txt.insertAdjacentHTML('beforeend',badges(x));
  const buy=art.querySelector('.sf-buy'); if(!buy)return;
  const price=buy.querySelector('b');
  const pp=perPrice(x);
  if(price)price.innerHTML=esc((H.xcd||(n=>'EC$'+Number(n).toFixed(2)))(pp.px))+' <small>/ '+esc(pp.u)+'</small>'+(pp.trade?' <small class="bs-trade">trade</small>':'');
  if(x.cut_to_length){
   const st=Number(x.length_step)>0?Number(x.length_step):1;
   const start=x.length_min!=null?Number(x.length_min):st;
   const btn=buy.querySelector('[data-add]');
   const box=document.createElement('div'); box.className='bs-len';
   box.innerHTML='<label class="bs-llab">Length <input type="number" class="bs-lamt" min="'+esc(x.length_min||st)+'" '+(x.length_max!=null?'max="'+esc(x.length_max)+'"':'')+' step="'+esc(st)+'" value="'+esc(start)+'" inputmode="decimal"> '+esc(pp.u)+'</label>'
    +'<label class="bs-qlab">Qty <input type="number" class="bs-qamt" min="1" max="99" step="1" value="1"></label>'
    +'<button type="button" class="btn sf-add bs-ladd">Add</button>'
    +'<p class="bs-lest muted"></p>';
   if(btn)btn.replaceWith(box); else buy.appendChild(box);
   const inp=box.querySelector('.bs-lamt'), qinp=box.querySelector('.bs-qamt'), est=box.querySelector('.bs-lest'), add=box.querySelector('.bs-ladd');
   const paint=()=>{const L=Math.max(Number(x.length_min)||st, Number(inp.value)||st); const q=Math.max(1,Math.min(99,Number(qinp.value)||1)); inp.value=L; qinp.value=q;
    let unit=Math.round(pp.px*L*100)/100;
    const measure=q*L; const br=(x.breaks||[]).filter(b=>Number(b.min_qty)<=measure).sort((a,b)=>Number(b.min_qty)-Number(a.min_qty))[0];
    if(br)unit=Math.round(Number(br.unit_price_xcd)*L*100)/100;
    est.textContent=(H.xcd?H.xcd(unit*q):('EC$'+(unit*q).toFixed(2)))+(br?' · Buy '+br.min_qty+' or more':'');};
   inp.addEventListener('change',paint); qinp.addEventListener('change',paint); paint();
   add.onclick=async()=>{
    if(add.disabled)return;
    const L=Math.max(Number(x.length_min)||st, Number(inp.value)||st); const q=Math.max(1,Math.min(99,Number(qinp.value)||1));
    inp.value=L; qinp.value=q; add.disabled=true;
    const unit=Math.round(pp.px*L*100)/100;
    try{
     if(C.cart&&C.cart.addLine){
      const r=await C.cart.addLine({product_id:id,qty:q,length:L,summary:L+' '+pp.u,unit:unit,name:x.name});
      if(r&&r.error){est.textContent=r.error.message||'Could not add';add.disabled=false;return}
     }else if(ctx.cart&&ctx.cart.add){ctx.cart.add(id,q)}
     if(typeof ctx.added==='function')ctx.added(); else {const m=el.querySelector('.sf-msg'); if(m){m.hidden=false;m.textContent='Added to cart'}}
    }catch(err){est.textContent=(err&&err.message)||'Could not add'}
    add.disabled=false;
   };
  }
 });
 const hero=el.querySelector('.sf-hero')||root;
 // calculators
 const calc=document.createElement('section'); calc.className='bs-calc';
 calc.innerHTML='<h2>Material calculators</h2><p class="muted">Results are estimates. You can add them to your cart or a materials list.</p>'
  +'<div class="bs-calc-tabs"><button type="button" class="btn ghost" data-bs-calc="blocks">Blocks</button><button type="button" class="btn ghost" data-bs-calc="cement">Cement</button><button type="button" class="btn ghost" data-bs-calc="paint">Paint</button></div>'
  +'<form class="bs-calc-form" hidden></form><p class="bs-calc-out muted"></p>';
 (el.querySelector('.sf-promo')||hero).insertAdjacentElement('afterend',calc);
 const form=calc.querySelector('.bs-calc-form'), out=calc.querySelector('.bs-calc-out');
 function calcForm(kind){
  form.hidden=false; form.dataset.kind=kind;
  if(kind==='blocks')form.innerHTML='<label>Wall length (ft) <input name="length_ft" type="number" min="1" step="0.1" required></label><label>Height (ft) <input name="height_ft" type="number" min="1" step="0.1" required></label><button type="submit" class="btn">Estimate</button>';
  if(kind==='cement')form.innerHTML='<label>Length (ft) <input name="length_ft" type="number" min="1" step="0.1" required></label><label>Width (ft) <input name="width_ft" type="number" min="1" step="0.1" required></label><label>Thickness (in) <input name="thickness_in" type="number" min="0.5" step="0.25" required></label><button type="submit" class="btn">Estimate</button>';
  if(kind==='paint')form.innerHTML='<label>Area (sq ft) <input name="area_sqft" type="number" min="1" step="1" required></label><label>Coats <input name="coats" type="number" min="1" max="6" value="2"></label><button type="submit" class="btn">Estimate</button>';
 }
 calc.querySelectorAll('[data-bs-calc]').forEach(b=>b.onclick=()=>calcForm(b.getAttribute('data-bs-calc')));
 form.onsubmit=async ev=>{
  ev.preventDefault(); out.textContent='Working…';
  const kind=form.dataset.kind, fd=new FormData(form), p={}; fd.forEach((v,k)=>p[k]=v);
  try{const sb=ctx.sb||(C.client&&await C.client()); const r=await sb.rpc('building_calc_suggest',{p_vendor:shop.id,p_kind:kind,p});
   if(r.error){out.textContent=r.error.message||'Could not estimate';return}
   const d=r.data; out.innerHTML=esc(d.note)+' <b>About '+esc(String(d.qty))+' '+esc(d.unit||'')+'</b>.'
    +(d.product_id?' <button type="button" class="btn ghost" data-bs-addest>Add to cart</button>':'')
    +'<span class="muted"> This is an estimate.</span>';
   const add=out.querySelector('[data-bs-addest]');
   if(add)add.onclick=async()=>{
    if(C.cart&&C.cart.addLine){await C.cart.addLine({product_id:d.product_id,qty:d.qty,name:(prods[d.product_id]||{}).name||'Estimated items'}); out.insertAdjacentText('beforeend',' Added.');}
    else if(ctx.cart&&ctx.cart.add)ctx.cart.add(d.product_id,d.qty);
   };
  }catch(e){out.textContent=(e&&e.message)||'Could not estimate'}
 };
 if(page.trade){const t=document.createElement('p'); t.className='bs-trade-note'; t.textContent='You are seeing trade prices at this shop.'; hero.insertAdjacentElement('afterbegin',t)}
 else if(C.client){
  const t=document.createElement('p'); t.className='bs-trade-note muted';
  t.innerHTML=page.trade_status==='pending'?'Trade account requested. The shop will review it.':'<button type="button" class="btn ghost" data-bs-trade>Request a trade account</button> (no credit; you still pay by card or on pickup).';
  hero.insertAdjacentElement('afterbegin',t);
  const b=t.querySelector('[data-bs-trade]'); if(b)b.onclick=async()=>{const sb=ctx.sb||await C.client(); const r=await sb.rpc('building_trade_request',{p_vendor:shop.id}); t.textContent=r.error?(r.error.message||'Could not request'):'Trade account requested. The shop will review it.';};
 }
 if(C.client){
  const box=document.createElement('section'); box.className='bs-lists';
  const paint=()=>{
   box.innerHTML='<h2>Materials lists</h2>'+(lists.length?('<ul>'+lists.map(l=>'<li><b>'+esc(l.name)+'</b> <small>'+(l.items||[]).length+' items</small> <button type="button" class="btn ghost" data-bs-tocart="'+esc(l.id)+'">Add to cart</button> <button type="button" class="btn ghost" data-bs-quote="'+esc(l.id)+'">Request a quote</button></li>').join('')+'</ul>'):'<p class="muted">Save a materials list, then buy it or send it as a quote request.</p>')
    +'<p><button type="button" class="btn ghost" data-bs-savelist>Save this shop\'s cart items to a list</button></p><p class="bs-lmsg muted" hidden></p>';
   box.querySelectorAll('[data-bs-tocart]').forEach(b=>b.onclick=async()=>{
    const sb=ctx.sb||await C.client(); const r=await sb.rpc('shopping_list_to_cart',{p_id:b.getAttribute('data-bs-tocart'),p_vendor:shop.id});
    const m=box.querySelector('.bs-lmsg'); m.hidden=false; m.textContent=r.error?(r.error.message||'Could not add'):('Added to cart'+(r.data&&r.data.skipped?' ('+r.data.skipped+' skipped)':''));
    if(C.cart&&C.cart.sync)try{await C.cart.sync(sb)}catch(e){}
   });
   box.querySelectorAll('[data-bs-quote]').forEach(b=>b.onclick=async()=>{
    const sb=ctx.sb||await C.client(); const r=await sb.rpc('building_quote_request_from_list',{p_vendor:shop.id,p_list:b.getAttribute('data-bs-quote')});
    const m=box.querySelector('.bs-lmsg'); m.hidden=false; m.textContent=r.error?(r.error.message||'Could not send'):'Quote request sent. The shop will reply with prices.';
   });
   const save=box.querySelector('[data-bs-savelist]'); if(save)save.onclick=async()=>{
    const name=prompt('Name this list','Materials list'); if(!name)return;
    const items=[];
    if(C.cart&&C.cart.lines)C.cart.lines().forEach(l=>{const p=(ctx.products||[]).find(q=>q.id===l.product_id); if(p&&p.vendorId===shop.id)items.push({product_id:l.product_id,qty:l.qty,length:l.length||null})});
    const sb=ctx.sb||await C.client(); const r=await sb.rpc('shopping_list_save',{p_id:null,p_name:name,p_items:items});
    const m=box.querySelector('.bs-lmsg'); m.hidden=false;
    if(r.error)m.textContent=r.error.message||'Could not save'; else {lists=r.data||[]; paint()}
   };
  };
  paint();
  calc.insertAdjacentElement('afterend',box);
 }
}

async function checkout(root){
 if(!root||!C.client)return;
 const sb=await C.client(); if(!sb)return;
 const f=root.closest('form')||document.querySelector('#cform')||document.querySelector('form');
 if(!f)return;
 const vids=[...f.querySelectorAll('input[name^="ful_"], .vful[data-v], [data-vendor]')].map(i=>i.name&&i.name.startsWith('ful_')?i.name.slice(4):(i.getAttribute&&(i.getAttribute('data-v')||i.getAttribute('data-vendor')))).filter(Boolean);
 for(const vid of [...new Set(vids)]){
  let page=null; try{const r=await sb.rpc('building_page',{p_vendor:vid}); if(!r.error)page=r.data}catch(e){continue}
  if(!page||!page.is_building_supplies)continue;
  const box=document.createElement('div'); box.className='bs-check'; box.dataset.bsVendor=vid;
  let slotHtml='';
  if(page.pickup&&page.pickup.enabled){
   let slots=[]; try{const s=await sb.rpc('building_slots',{p_vendor:vid}); if(!s.error&&s.data)slots=(s.data.slots||[]).filter(x=>!x.full)}catch(e){}
   slotHtml='<label class="bs-slot">Yard pickup time<select id="bs_slot_'+esc(vid)+'" required><option value="">Choose a time</option>'
     +slots.map(s=>'<option value="'+esc(s.start)+'">'+esc(when(s.start))+(s.remaining!=null?' ('+s.remaining+' left)':'')+'</option>').join('')
     +'</select></label>';
  }
  const fee=page.heavy_delivery_enabled&&Number(page.heavy_delivery_fee_xcd)>0?('<p class="muted">Heavy-item delivery fee (when delivery is available): '+esc(money(page.heavy_delivery_fee_xcd))+(page.heavy_delivery_basis==='vehicle'?' (by vehicle size)':page.heavy_delivery_basis==='weight'?' (by weight)':'')+'. Delivery is still coming soon — choose yard pickup for now.</p>'):'<p class="muted">Yard pickup. Delivery is coming soon.</p>';
  box.innerHTML='<h4>Building Supplies checkout</h4>'+slotHtml+fee;
  const radio=f.querySelector('input[name="ful_'+vid+'"]');
  const wrap=radio?radio.closest('fieldset,div,.obox,.osum')||radio.parentElement:f;
  wrap.appendChild(box);
 }
}

async function productPage(root,productId,vendorId){
 if(!root||!productId||!vendorId||!C.client)return;
 try{
  const sb=await C.client(); if(!sb)return;
  const r=await sb.rpc('building_page',{p_vendor:vendorId});
  if(r.error||!r.data||!r.data.is_building_supplies)return;
  const x=(r.data.products||{})[productId]; if(!x)return;
  const html=badges(x); if(!html)return;
  if(root.querySelector('.bs-badges'))return;
  const dest=root.querySelector('p:not(.price):not(.muted)')||root.querySelector('h1');
  if(dest)dest.insertAdjacentHTML('afterend',html);
 }catch(e){}
}

C.building={enhance,checkout,badges,productPage};
})();

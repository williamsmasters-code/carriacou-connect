// v1.28 Food Store template (Phase 5), customer side. Runs on top of the aisle storefront (storefront.js):
// aisle tiles, local / best-by / chilled / frozen / pack / stock badges, a weight stepper for items sold by weight,
// Buy again and saved lists. On checkout: pickup-slot picker and the estimated-weight agreement.
(function(){
const C=window.CC||(window.CC={});
const TZ='America/Grenada';
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const when=d=>{try{return new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})}catch(e){return ''}};
const dateOnly=d=>{try{return new Date(d+'T12:00:00').toLocaleDateString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric'})}catch(e){return d||''}};

function badges(x){
 const a=[];
 if(x.is_local)a.push('<span class="fs-badge fs-local">Local</span>');
 if(x.is_chilled)a.push('<span class="fs-badge fs-chill">Chilled</span>');
 if(x.is_frozen)a.push('<span class="fs-badge fs-froz">Frozen</span>');
 if(x.pack_label)a.push('<span class="fs-badge">'+esc(x.pack_label)+'</span>');
 if(x.best_by_date&&String(x.best_by_date).trim())a.push('<span class="fs-badge fs-by">Best by '+esc(dateOnly(x.best_by_date))+'</span>');
 if(x.stock_level==='sold_out')a.push('<span class="fs-badge fs-out">Sold out</span>');
 else if(x.stock_level==='low')a.push('<span class="fs-badge fs-low">Low stock</span>');
 else if(x.stock_level==='in_stock')a.push('<span class="fs-badge fs-in">In stock</span>');
 else if(x.stock_qty!=null)a.push('<span class="fs-badge">'+esc(String(x.stock_qty))+' in stock</span>');
 return a.length?'<p class="fs-badges">'+a.join(' ')+'</p>':'';
}

function stepFor(x){const s=Number(x.weight_step);return s>0?s:0.25}
function clampW(x,v){
 let n=Math.round(Number(v)*1000)/1000;
 const mn=x.weight_min!=null?Number(x.weight_min):stepFor(x);
 const mx=x.weight_max!=null?Number(x.weight_max):(x.max_per_order!=null?Number(x.max_per_order):20);
 if(!(n>0))n=mn; if(n<mn)n=mn; if(n>mx)n=mx;
 const st=x.weight_step!=null?Number(x.weight_step):null;
 if(st>0)n=Math.round(n/st)*st,n=Math.round(n*1000)/1000;
 return n;
}

async function enhance(el,ctx,opts){
 const shop=ctx.shop; if(!shop||!shop.id)return;
 let page=null,again=[],lists=[];
 try{const sb=ctx.sb||(C.client&&await C.client()); if(!sb)return;
  const r=await sb.rpc('foodstore_page',{p_vendor:shop.id});
  if(r.error||!r.data||!r.data.is_food_store)return;
  page=r.data;
  try{const u=await sb.auth.getUser(); if(u&&u.data&&u.data.user){
    const b=await sb.rpc('foodstore_buy_again',{p_vendor:shop.id}); if(!b.error)again=b.data||[];
    const l=await sb.rpc('my_shopping_lists'); if(!l.error)lists=l.data||[];
  }}catch(e){}
 }catch(e){return}
 const H=ctx.helpers||C, prods=page.products||{};
 const root=el.querySelector('.sf')||el;
 root.classList.add('sf-food-store');
 const chips=el.querySelector('.sf-chips');
 if(chips){chips.classList.add('fs-aisles'); chips.setAttribute('aria-label','Aisles')}
 Object.keys(prods).forEach(id=>{
  const x=prods[id], art=el.querySelector('#sf-item-'+CSS.escape(String(id).replace(/[^a-z0-9-]/gi,'')))||el.querySelector('[data-add="'+CSS.escape(id)+'"]')&&el.querySelector('[data-add="'+CSS.escape(id)+'"]').closest('.sf-item');
  if(!art||!x)return;
  const txt=art.querySelector('.sf-txt'); if(txt&&!art.querySelector('.fs-badges'))txt.insertAdjacentHTML('beforeend',badges(x));
  const buy=art.querySelector('.sf-buy'); if(!buy)return;
  const price=buy.querySelector('b');
  if(x.sell_mode==='weight'){
   const unit=x.weight_unit||'lb', st=stepFor(x), start=clampW(x,x.weight_min!=null?x.weight_min:st);
   if(price)price.innerHTML=esc((H.xcd||(n=>'EC$'+Number(n).toFixed(2)))(x.price_xcd))+' <small>/ '+esc(unit)+'</small>';
   const btn=buy.querySelector('[data-add]');
   const box=document.createElement('div'); box.className='fs-w';
   box.innerHTML='<label class="fs-wlab">Amount <input type="number" class="fs-wamt" min="'+esc(x.weight_min||st)+'" '+(x.weight_max!=null?'max="'+esc(x.weight_max)+'"':'')+' step="'+esc(st)+'" value="'+esc(start)+'" inputmode="decimal"> '+esc(unit)+'</label>'
    +'<button type="button" class="btn sf-add fs-wadd">Add</button>'
    +'<p class="fs-west muted"></p>';
   if(btn)btn.replaceWith(box); else buy.appendChild(box);
   const inp=box.querySelector('.fs-wamt'), est=box.querySelector('.fs-west'), add=box.querySelector('.fs-wadd');
   const paint=()=>{const w=clampW(x,inp.value); inp.value=w; const p=Math.round(Number(x.price_xcd)*w*100)/100; est.textContent='About '+(H.xcd?H.xcd(p):('EC$'+p.toFixed(2)))+' (estimated)';};
   inp.addEventListener('change',paint); paint();
   add.onclick=async()=>{
    if(add.disabled)return;
    const w=clampW(x,inp.value); inp.value=w; add.disabled=true;
    const p=ctx.products.find(q=>q.id===id)||{id,name:x.name,price:x.price_xcd};
    const unitP=Math.round(Number(x.price_xcd)*w*100)/100;
    try{
     if(C.cart&&C.cart.addLine){
      const r=await C.cart.addLine({product_id:id,qty:1,weight:w,summary:w+' '+unit+' (estimated)'+(x.pack_label?' · '+x.pack_label:''),unit:unitP,name:p.name||x.name});
      if(r&&r.error){est.textContent=r.error.message||'Could not add';add.disabled=false;return}
     }else if(ctx.cart&&ctx.cart.add){ctx.cart.add(id,1)}
     if(typeof ctx.added==='function')ctx.added(); else {
      const m=el.querySelector('.sf-msg'); if(m){m.hidden=false;m.textContent='Added to cart'}
     }
    }catch(err){est.textContent=(err&&err.message)||'Could not add'}
    add.disabled=false;
   };
  }
 });
 const hero=el.querySelector('.sf-hero')||root;
 if(again.length){
  const wrap=document.createElement('section'); wrap.className='fs-again'; wrap.innerHTML='<h2>Buy again</h2><div class="fs-again-row">'+again.map(a=>{
   const x=prods[a.product_id]||{};
   return '<button type="button" class="fs-again-item" data-fs-again="'+esc(a.product_id)+'" data-fs-w="'+(a.weight||'')+'">'+esc(a.name)+(a.weight?' <small>'+esc(a.weight)+' '+(x.weight_unit||'lb')+'</small>':'')+'</button>';
  }).join('')+'</div>';
  const promo=el.querySelector('.sf-promo'); (promo||hero).insertAdjacentElement('afterend',wrap);
  wrap.querySelectorAll('[data-fs-again]').forEach(b=>b.onclick=()=>{
   const id=b.getAttribute('data-fs-again'); const art=el.querySelector('#sf-item-'+CSS.escape(String(id).replace(/[^a-z0-9-]/gi,'')));
   if(art){const w=b.getAttribute('data-fs-w'); const inp=art.querySelector('.fs-wamt'); if(inp&&w)inp.value=w; art.scrollIntoView({behavior:'smooth',block:'center'}); const add=art.querySelector('.fs-wadd, [data-add]'); if(add)add.click()}
  });
 }
 // saved lists (signed in): a compact box
 if(C.client){
  const box=document.createElement('section'); box.className='fs-lists';
  const paint=()=>{
   box.innerHTML='<h2>Your lists</h2>'+(lists.length?('<ul>'+lists.map(l=>'<li><b>'+esc(l.name)+'</b> <small>'+(l.items||[]).length+' items</small> <button type="button" class="btn ghost" data-fs-tocart="'+esc(l.id)+'">Add to cart</button></li>').join('')+'</ul>'):'<p class="muted">Save items you buy often. Sign in to keep lists across devices.</p>')
    +'<p><button type="button" class="btn ghost" data-fs-savelist>Save this shop\'s cart items to a list</button></p><p class="fs-lmsg muted" hidden></p>';
   box.querySelectorAll('[data-fs-tocart]').forEach(b=>b.onclick=async()=>{
    const sb=ctx.sb||await C.client(); const r=await sb.rpc('shopping_list_to_cart',{p_id:b.getAttribute('data-fs-tocart'),p_vendor:shop.id});
    const m=box.querySelector('.fs-lmsg'); m.hidden=false; m.textContent=r.error?(r.error.message||'Could not add'):('Added to cart'+(r.data&&r.data.skipped?' ('+r.data.skipped+' skipped)':''));
    if(C.cart&&C.cart.sync)try{await C.cart.sync(sb)}catch(e){}
   });
   const save=box.querySelector('[data-fs-savelist]'); if(save)save.onclick=async()=>{
    const name=prompt('Name this list','My list'); if(!name)return;
    const items=[];
    if(C.cart&&C.cart.lines)C.cart.lines().forEach(l=>{const p=(ctx.products||[]).find(q=>q.id===l.product_id); if(p&&p.vendorId===shop.id)items.push({product_id:l.product_id,qty:l.qty,weight:l.weight||null})});
    const sb=ctx.sb||await C.client(); const r=await sb.rpc('shopping_list_save',{p_id:null,p_name:name,p_items:items});
    const m=box.querySelector('.fs-lmsg'); m.hidden=false;
    if(r.error)m.textContent=r.error.message||'Could not save'; else {lists=r.data||[]; paint()}
   };
  };
  paint();
  const after=el.querySelector('.fs-again')||el.querySelector('.sf-promo')||hero;
  after.insertAdjacentElement('afterend',box);
 }
}

async function checkout(root){
 // inject slot picker + weight agreement into each vendor block on checkout.html
 if(!root||!C.client)return;
 const sb=await C.client(); if(!sb)return;
 // vendor name headings — we need vendor ids from plan radio names ful_<uuid>
 const f=root.closest('form')||document.querySelector('#cform')||document.querySelector('form');
 if(!f)return;
 const vids=[...f.querySelectorAll('input[name^="ful_"], .vful[data-v], [data-vendor]')].map(i=>i.name&&i.name.startsWith('ful_')?i.name.slice(4):(i.getAttribute&&(i.getAttribute('data-v')||i.getAttribute('data-vendor')))).filter(Boolean);
 for(const vid of [...new Set(vids)]){
  let page=null; try{const r=await sb.rpc('foodstore_page',{p_vendor:vid}); if(!r.error)page=r.data}catch(e){continue}
  if(!page||!page.is_food_store)continue;
  const host=f;
  const box=document.createElement('div'); box.className='fs-check'; box.dataset.fsVendor=vid;
  let slotHtml='';
  if(page.pickup&&page.pickup.enabled){
   let slots=[]; try{const s=await sb.rpc('foodstore_slots',{p_vendor:vid}); if(!s.error&&s.data)slots=(s.data.slots||[]).filter(x=>!x.full)}catch(e){}
   slotHtml='<label class="fs-slot">Pickup time<select id="fs_slot_'+esc(vid)+'" required><option value="">Choose a time</option>'
     +slots.map(s=>'<option value="'+esc(s.start)+'">'+esc(when(s.start))+(s.remaining!=null?' ('+s.remaining+' left)':'')+'</option>').join('')
     +'</select></label>';
  }
  const hasW=!!(C.cart&&C.cart.lines&&C.cart.lines().some(l=>l.weight&&/*same vendor later*/true));
  // we cannot always know vendor from a line without products; show agree if the shop sells by weight at all
  const pct=page.max_weight_increase_pct!=null?page.max_weight_increase_pct:10;
  const agree='<label class="fs-agree"><input type="checkbox" id="fs_agree_'+esc(vid)+'"> I understand prices for items sold by weight are estimated, and the packed amount can go up by up to '+esc(String(pct))+'% (any extra is paid on pickup).</label>';
  box.innerHTML='<h4>Food Store checkout</h4>'+slotHtml+agree;
  // insert after this vendor's fulfilment radios if possible
  const radio=f.querySelector('input[name="ful_'+vid+'"]');
  const wrap=radio?radio.closest('fieldset,div,.obox,.osum')||radio.parentElement:host;
  wrap.appendChild(box);
 }
}


async function productPage(root,productId,vendorId){
 if(!root||!productId||!vendorId||!C.client)return;
 try{
  const sb=await C.client(); if(!sb)return;
  const r=await sb.rpc('foodstore_page',{p_vendor:vendorId});
  if(r.error||!r.data||!r.data.is_food_store)return;
  const x=(r.data.products||{})[productId]; if(!x)return;
  const html=badges(x); if(!html)return;
  if(root.querySelector('.fs-badges'))return;
  const dest=root.querySelector('p:not(.price):not(.muted)')||root.querySelector('h1');
  if(dest)dest.insertAdjacentHTML('afterend',html);
 }catch(e){}
}

C.foodstore={enhance,checkout,badges,productPage};
})();

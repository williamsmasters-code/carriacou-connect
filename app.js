(function(){
const $=s=>document.querySelector(s);
const esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const xcd=n=>'EC$'+Number(n).toFixed(2);
const qs=new URLSearchParams(location.search);
// v1.25: the storefront a shopper last looked at, per shop (the default pickup location at checkout)
const sfPick={get(v){try{return (JSON.parse(localStorage.getItem('cc_sf_pick_v1'))||{})[v]||null}catch(e){return null}},set(v,id){try{const m=JSON.parse(localStorage.getItem('cc_sf_pick_v1'))||{};m[v]=id;localStorage.setItem('cc_sf_pick_v1',JSON.stringify(m))}catch(e){}}};
let DATA;
// ---- cart: CC.cart (server cart when signed in; localStorage is the guest cart / cache) ----
const KEY='cconnect_cart_v1';
const C=()=>window.CC&&window.CC.cart;
const qtyOf=q=>C()?C().qtyOf(q):(n=>{const x=Math.floor(Number(n));return Number.isFinite(x)&&x>0?Math.min(99,x):0})(q);
const idOk=id=>C()?C().idOk(id):!!(id&&id!=='undefined'&&id!=='null');
const rawCart=()=>{try{const c=JSON.parse(localStorage.getItem(KEY));return c&&typeof c==='object'&&!Array.isArray(c)?c:{}}catch(e){return{}}};
const getCart=()=>C()?C().getLocal():(raw=>{const out={};let dirty=false;for(const[id,q]of Object.entries(raw)){const n=qtyOf(q);if(idOk(id)&&n){if(n!==q)dirty=true;out[id]=n}else dirty=true}if(dirty)localStorage.setItem(KEY,JSON.stringify(out));return out})(rawCart());
const saveCart=c=>{if(C())return C().replace(c);localStorage.setItem(KEY,JSON.stringify(c));badge()};
function addCart(id,q){if(C())return C().add(id,q);if(!idOk(id))return;const n=qtyOf(q);if(!n)return;const c=getCart();c[id]=Math.min(99,(c[id]||0)+n);saveCart(c)}
function badge(){if(window.CC&&window.CC.cartBadge)return window.CC.cartBadge();const e=$('#cartCount');if(e)e.textContent=window.CC&&window.CC.cartCount?window.CC.cartCount(getCart()):Object.values(getCart()).reduce((a,b)=>a+(Number(b)||0),0)}
// Drop cart lines whose product is missing, inactive (not in the loaded catalogue) or has an invalid qty, then refresh the badge.
// Only call after a successful product load — never when loadError left the catalogue empty, or a valid cart would be wiped.
// When signed in, the same prune is written through to the server cart (debounced).
function pruneCart(products){if(C())return C().prune(products);const ok=new Set((products||[]).map(p=>p&&p.id).filter(idOk));const raw=rawCart(),next={};for(const[id,q]of Object.entries(raw)){const n=qtyOf(q);if(idOk(id)&&n&&ok.has(id))next[id]=n}const same=Object.keys(raw).length===Object.keys(next).length&&Object.keys(next).every(k=>qtyOf(raw[k])===next[k]);if(!same)localStorage.setItem(KEY,JSON.stringify(next));badge();return next}
// ---- placeholder SVG images ----
function shade(hex,p){const n=parseInt(hex.slice(1),16);const f=v=>Math.max(0,Math.min(255,Math.round(v+(p>0?(255-v):v)*p)));return'#'+[n>>16,(n>>8)&255,n&255].map(f).map(v=>v.toString(16).padStart(2,'0')).join('')}
function svg(p,v){const c=p.color,l=shade(c,.45),d=shade(c,-.3);
const art=[
`<circle cx="200" cy="130" r="70" fill="${l}"/><path d="M0 220 Q100 180 200 220 T400 220 V300 H0Z" fill="${d}"/>`,
`<rect x="110" y="80" width="180" height="140" rx="20" fill="${l}"/><circle cx="200" cy="150" r="40" fill="${d}"/>`,
`<path d="M200 60 L300 230 H100Z" fill="${l}"/><circle cx="90" cy="70" r="30" fill="#f4b942"/><rect y="250" width="400" height="50" fill="${d}"/>`][v%3];
const t=p.name.replace('SAMPLE ','');
const s=`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300"><rect width="400" height="300" fill="${c}"/>${art}<text x="200" y="280" font-family="sans-serif" font-size="20" font-weight="700" fill="#fff" text-anchor="middle">${esc(t).slice(0,28)}</text><text x="10" y="20" font-family="sans-serif" font-size="12" fill="#fff">SAMPLE</text></svg>`;
return'data:image/svg+xml;utf8,'+encodeURIComponent(s)}
const img=(p,v=0,cls='ph')=>p.imageUrl&&v===0?`<img class="${cls}" alt="${esc(p.name)}" src="${esc(p.imageUrl)}" data-fb="${esc(svg(p,0))}" loading="lazy">`:`<img class="${cls}" alt="${esc(p.name)} (placeholder image ${v+1})" src="${svg(p,v)}" loading="lazy">`;
const vendor=id=>DATA.vendors.find(v=>v.id===id)||{id:'',name:'Unknown vendor',tier:'Lite',location:'',about:''};
const tierBadge=t=>`<span class="badge t-${t.replace('+','')}">${esc(t)}</span>`;
document.addEventListener('error',e=>{const t=e.target;if(t&&t.tagName==='IMG'&&t.dataset.fb&&t.src!==t.dataset.fb)t.src=t.dataset.fb},true);
const ICON={food:'<path d="M6 40c0-14 10-26 30-30-2 18-14 30-30 30zM6 40 28 18"/>',crafts:'<path d="M24 6a18 18 0 1 0 0 36c4 0 4-5 1-7s-1-7 4-7h6c5 0 7-3 7-7 0-9-8-15-18-15zM15 22h.1M22 15h.1M32 17h.1"/>',fashion:'<path d="M17 6 6 13l5 9 5-3v23h16V19l5 3 5-9-11-7c-1 4-4 6-7 6s-6-2-7-6z"/>',beauty:'<path d="M24 6c3 7 8 10 14 10-4 6-4 12 0 18-6 0-11 3-14 10-3-7-8-10-14-10 4-6 4-12 0-18 6 0 11-3 14-10z"/>',sea:'<path d="M6 30h36l-6 10H12zM24 6v24M24 8l14 20H24M22 12 12 28h10"/>',home:'<path d="M24 42V22M24 28c-8 0-12-6-12-12 8 0 12 5 12 12zM24 24c0-8 5-12 12-12 0 8-4 12-12 12zM14 42h20"/>'};
const catIcon=id=>`<svg viewBox="0 0 48 48" aria-hidden="true">${ICON[id]||ICON.home}</svg>`;
const plab=l=>l==='real'?'<span class="plabel real">Real photo</span>':l==='stock'?'<span class="plabel stock">Stock photo – actual item may differ</span>':'';
const card=p=>`<a class="card" href="product.html?id=${p.id}"><div class="imgw">${img(p)}${p.imageUrl?plab(p.imageLabel||'stock'):''}</div><div class="body"><h3><span data-tr="product:${esc(p.id)}:name">${esc(p.name)}</span></h3><div class="muted">${esc(vendor(p.vendorId).name)}</div><div class="price">${xcd(p.price)} XCD</div></div></a>`;
// ---- pages ----
const pages={
home(){
// v1.18 live counts (public_market_counts RPC: two numbers only). A dash stays if the fetch fails.
(async()=>{const sv=$('#st-v'),si=$('#st-i');if(!sv||!si||!window.CC.configured)return;try{const sb=await window.CC.client();const r=await sb.rpc('public_market_counts');const d=r&&r.data;if(r.error||!d||!Number.isFinite(+d.vendors)||!Number.isFinite(+d.items))return;sv.textContent=(+d.vendors).toLocaleString('en');si.textContent=(+d.items).toLocaleString('en')}catch(e){}})();
const promos=async()=>{const pb=$('#promos');if(!pb||!DATA.live||!window.CC.configured)return;try{const sb=await window.CC.client();const r=await sb.rpc('public_featured_campaigns');if(r.error||!Array.isArray(r.data)||!r.data.length)return;
 pb.innerHTML='<div class="sec-head"><div><span class="kicker">On now</span><h2>Promotions</h2></div></div><div class="promos">'+r.data.map(c=>'<a class="promo" href="vendor.html?id='+encodeURIComponent(c.vendor_id)+'"><span class="promo-v">'+esc(c.vendor_name)+'</span><b>'+esc(c.name)+'</b>'+(c.headline?'<span>'+esc(c.headline)+'</span>':'')+'<small>Until '+esc(c.ends_on)+(c.has_discount?' · discount code at checkout':'')+'</small></a>').join('')+'</div>'}catch(e){}};
$('#cats').innerHTML=DATA.categories.map(c=>`<a class="cat" style="--c:${esc(c.color)}" href="browse.html?cat=${c.id}">${catIcon(c.id)}<span>${esc(c.name)}</span></a>`).join('');
$('#featured').innerHTML=DATA.products.filter(p=>p.featured).map(card).join('');
// v1.19 featured ranking: Bayesian average + recency (public_product_scores, see reviews.sql). Keeps the flag order if the RPC is missing.
if(DATA.live&&window.CC.configured&&window.CC.reviews){(async()=>{try{const sb=await window.CC.client();const fp=DATA.products.filter(p=>p.featured);if(fp.length<2)return;const s=await window.CC.reviews.featuredSort(sb,fp);$('#featured').innerHTML=s.map(card).join('')}catch(e){}})()}
promos();
$('#vendors').innerHTML=DATA.vendors.map(v=>`<a class="card vcard" href="vendor.html?id=${v.id}"><div class="body"><h3>${esc(v.name)}</h3>${tierBadge(v.tier)}<div class="muted">${esc(v.location)}</div></div></a>`).join('')},
browse(){
const cs=$('#cat'),vs=$('#vend');
cs.innerHTML='<option value="">All categories</option>'+DATA.categories.map(c=>`<option value="${c.id}">${esc(c.name)}</option>`).join('');
vs.innerHTML='<option value="">All vendors</option>'+DATA.vendors.map(c=>`<option value="${c.id}">${esc(c.name)}</option>`).join('');
cs.value=qs.get('cat')||'';$('#q').value=qs.get('q')||'';
const run=()=>{const q=$('#q').value.toLowerCase(),sort=$('#sort').value;
let r=DATA.products.filter(p=>(!cs.value||p.category===cs.value)&&(!vs.value||p.vendorId===vs.value)&&(!q||(p.name+p.description+vendor(p.vendorId).name).toLowerCase().includes(q)));
if(sort==='lo')r.sort((a,b)=>a.price-b.price);if(sort==='hi')r.sort((a,b)=>b.price-a.price);
$('#count').textContent=r.length+' product(s)';$('#list').innerHTML=r.map(card).join('')||'<p>No products match.</p>'};
['input','change'].forEach(e=>document.querySelector('.filters').addEventListener(e,run));run()},
vendor(sf){const sslug=(qs.get('s')||'').trim().toLowerCase();
// v1.25 several storefronts: vendor.html?s=<web address> shows one storefront (its name, location, page type and products).
if(sslug&&sf===undefined){const na=()=>{$('#v').innerHTML='<div class="empty"><h3>This storefront is not open right now</h3><p>It may be paused, or the link may be old. <a href="browse.html">Browse the marketplace</a></p></div>'};
 if(!DATA.live||!window.CC.configured){na();return}
 (async()=>{let r=null;try{const sb=await window.CC.client();const x=await sb.rpc('storefront_public',{p_slug:sslug});r=x.error?null:x.data}catch(e){}if(!r||!DATA.vendors.some(v=>v.id===r.vendor_id)){na();return}this.vendor(r)})();return}
// v1.26: vendor.html?id=<shop> is the main storefront: fetch it first (its own look and product list); any problem shows the page as before.
if(!sslug&&sf===undefined&&qs.get('id')&&DATA.live&&window.CC.configured&&DATA.vendors.some(x=>x.id===qs.get('id'))){(async()=>{let m=null;try{const sb=await window.CC.client();
 const r=sb?await Promise.race([sb.rpc('shop_storefronts',{p_vendor_ids:[qs.get('id')]}),new Promise(res=>setTimeout(()=>res(null),4000))]):null;
 if(r&&!r.error&&Array.isArray(r.data)&&r.data[0]){const all=r.data[0].storefronts||[];m=all.find(s=>s.is_primary)||null;if(m)m=Object.assign({},m,{siblings:all})}}catch(e){}this.vendor(m)})();return}
const v=DATA.vendors.find(x=>x.id===(sf?sf.vendor_id:qs.get('id')));if(!v){$('#v').innerHTML='<div class="empty"><h3>This business is not available right now</h3><p>It may not be open yet, or it may have paused its shop. <a href="browse.html">Browse the marketplace</a></p></div>';return}
const xsf=sf&&!sf.is_primary?sf:null,shopName=xsf?xsf.name:v.name;window.CC.sfCurrent=sf||null;
document.title=shopName+' – Carriacou Connect';
let ps=DATA.products.filter(p=>p.vendorId===v.id);if(sf&&Array.isArray(sf.product_ids)){const keep=new Set(sf.product_ids);ps=ps.filter(p=>keep.has(p.id))}
if(sf)sfPick.set(v.id,sf.id);
const def=()=>{$('#v').innerHTML=`<span class="kicker">${xsf?'Storefront of '+esc(v.name):'Vendor'}</span><h1>${esc(shopName)} ${tierBadge(v.tier)}</h1><p>${esc(v.about)}<br><span class="muted">${xsf?esc([xsf.location_name,xsf.address].filter(Boolean).join(', ')||v.location)+' · '+ps.length+' product'+(ps.length===1?'':'s'):`${esc(v.location)}${/,/.test(v.location||'')?'':', Carriacou'} · ${esc(v.tier)} plan · ${ps.length} of ${DATA.tiers[v.tier]??'unlimited'} product slots used`}</span></p><div class="grid">${ps.map(card).join('')}</div>`};
const ctx={shop:xsf?Object.assign({},v,{name:xsf.name,location:[xsf.location_name,xsf.address].filter(Boolean).join(', ')||v.location}):v,storefront:sf||null,products:ps,cart:{get:getCart,add:addCart,count:()=>Object.values(getCart()).reduce((a,b)=>a+b,0),refreshBadge:badge},helpers:{esc,card,xcd,img:p=>img(p),productUrl:id=>'product.html?id='+encodeURIComponent(id)}};
const defL=()=>{def();if(window.CC.look)window.CC.look.apply($('#v'),sf&&sf.look||null,{kind:'standard'})};   // v1.26: the storefront's own look
if(window.CC.shopLayout)window.CC.shopLayout.render($('#v'),ctx,defL);else defL();
// v1.25: a shop with several storefronts shows them as links above the page (the one you are on is marked), with the pickup details.
if(DATA.live&&window.CC.configured){(async()=>{try{let list=sf?sf.siblings:null,cur=sf;
 if(!list){const sb=await window.CC.client();if(!sb)return;const r=await sb.rpc('shop_storefronts',{p_vendor_ids:[v.id]});if(r.error||!Array.isArray(r.data)||!r.data[0])return;const all=r.data[0].storefronts||[];list=all;cur=all.find(s=>s.is_primary)||null;if(cur&&all.length>1)sfPick.set(v.id,cur.id)}
 if(!list||list.length<2||document.getElementById('sfLocBar'))return;
 const bar=document.createElement('div');bar.className='sf-locbar';bar.id='sfLocBar';bar.setAttribute('role','navigation');bar.setAttribute('aria-label','Storefronts of '+v.name);
 bar.innerHTML='<div class="sflb-links"><span class="muted">Storefronts:</span>'+list.map(s=>'<a href="vendor.html?s='+encodeURIComponent(s.slug)+'"'+(cur&&s.id===cur.id?' aria-current="page" class="on"':'')+'>'+esc(s.name)+(s.location_name?' <small>'+esc(s.location_name)+'</small>':'')+'</a>').join('')+'</div>'
  +(cur&&(cur.address||cur.location_name||cur.pickup_note)?'<p class="sflb-here"><b>Pickup here:</b> '+esc([cur.location_name,cur.address].filter(Boolean).join(', '))+(cur.pickup_note?' · '+esc(cur.pickup_note):'')+'</p>':'');
 const el=$('#v');el.parentNode.insertBefore(bar,el)}catch(e){}})()}
// v1.24.1: the shop's owner and sub-admins get an Edit storefront button that opens the Storefront tab of their dashboard.
if(DATA.live&&window.CC.configured){(async()=>{try{const sb=await window.CC.client();if(!sb)return;const s=await sb.auth.getSession();const u=s&&s.data&&s.data.session&&s.data.session.user;if(!u)return;
 let c=null;try{c=JSON.parse(localStorage.getItem('cc_role_v1'))}catch(e){}if(c&&c.uid===u.id&&(c.r==='customer'||c.r==='admin'))return;
 const r=await sb.rpc('my_vendor_access');if(r.error||!Array.isArray(r.data))return;
 const a=r.data.find(x=>x&&x.vendor_id===v.id&&(x.is_owner||(x.status==='active'&&['admin','subadmin'].includes(x.role))));if(!a||document.getElementById('sfTeamBar'))return;
 const bar=document.createElement('div');bar.className='sf-teambar';bar.id='sfTeamBar';
 let boardLink='';
 if(a.is_owner&&window.CC.boardEntry){
  const isTpl=window.CC.boardEntry.isTpl;
  const keyOf=s=>s&&(s.template||s.template_key||(s.info&&s.info.template));
  let food=isTpl(keyOf(sf));
  if(!food&&sf&&Array.isArray(sf.siblings))food=sf.siblings.some(s=>isTpl(keyOf(s)));
  if(!food){try{const lr=await sb.rpc('shop_layout',{p_vendor:v.id});food=!!(lr.data&&lr.data.mode==='template'&&isTpl(lr.data.template))}catch(e){}}
  if(food)boardLink=window.CC.boardEntry.publicHtml(v.id);
 }
 bar.innerHTML='<span>'+(a.is_owner?'This is your shop.':'You manage this shop.')+'</span>'+boardLink+'<a class="btn sm" id="sfEditBtn" href="dashboard-vendor.html?v='+encodeURIComponent(v.id)+'#storefront">Edit storefront</a><a class="btn ghost sm" href="dashboard-vendor.html?v='+encodeURIComponent(v.id)+'">Vendor dashboard</a>';
 const el=$('#v');el.parentNode.insertBefore(bar,el)}catch(e){}})()}
if(DATA.live&&window.CC.configured&&window.CC.reviews){(async()=>{try{const sb=await window.CC.client();let b=document.getElementById('rv-shop');if(!b){b=document.createElement('div');b.id='rv-shop';$('#v').before(b)}await window.CC.reviews.shopMount(b,sb,v.id)}catch(e){}})()}
if(DATA.live&&window.CC.configured&&window.CC.shopGiftCards){(async()=>{try{const sb=await window.CC.client();let b=document.getElementById('sgc-pub-mount');if(!b){b=document.createElement('div');b.id='sgc-pub-mount';$('#v').after(b)}window.CC.shopGiftCards.maybePublic(b,sb,v.id)}catch(e){}})()}},
async product(){const p=DATA.products.find(x=>x.id===qs.get('id'));if(!p){$('#p').innerHTML='<p>Product not found.</p>';return}
document.title=p.name+' – Carriacou Connect';const v=vendor(p.vendorId),cat=DATA.categories.find(c=>c.id===p.category)||DATA.categories[0];
$('#p').innerHTML=`<div class="detail"><div id="gwrap"></div>
<div class="buy"><h1 data-tr="product:${esc(p.id)}:name">${esc(p.name)}</h1><p class="price">${xcd(p.price)} XCD</p><p data-tr="product:${esc(p.id)}:description">${esc(p.description)}</p>
<p class="muted">Category: <a href="browse.html?cat=${cat.id}">${esc(cat.name)}</a><br>Sold by <a href="vendor.html?id=${v.id}">${esc(v.name)}</a> ${tierBadge(v.tier)}</p>
<label>Qty <input id="qty" type="number" min="1" max="99" value="1" style="width:5rem"></label> <button class="btn" id="add">Add to cart</button><p id="msg" role="status"></p></div></div>`;
// gallery: real photos (swipe / scroll-snap + thumbnails), else the three placeholder pictures
const gallery=(urls,labs)=>{const real=urls.length>0,n=real?urls.length:3;labs=labs||[];
 const lab=i=>real?plab(labs[i]||'stock'):'';
 const src=i=>real?urls[i]:svg(p,i),alt=i=>real?`${p.name}, photo ${i+1} of ${n}`:`${p.name} (placeholder image ${i+1})`;
 $('#gwrap').innerHTML=`<div class="gal"><div class="gal-track" id="gtrack" tabindex="0" role="group" aria-roledescription="carousel" aria-label="Product photos">${Array.from({length:n},(_,i)=>`<div class="gal-slide" role="group" aria-label="Photo ${i+1} of ${n}"><img class="main-img" alt="${esc(alt(i))}" src="${esc(src(i))}" data-fb="${esc(svg(p,i%3))}"${i?' loading="lazy"':''}>${lab(i)}${real?`<button type="button" class="gal-zoom" data-i="${i}" aria-label="Open photo ${i+1} full size">⤢</button>`:''}</div>`).join('')}</div>
 ${n>1?`<button type="button" class="gal-nav prev" id="gprev" aria-label="Previous photo">‹</button><button type="button" class="gal-nav next" id="gnext" aria-label="Next photo">›</button><span class="gal-count" id="gcount" aria-live="polite">1 / ${n}</span>`:''}</div>
 ${n>1?`<div class="thumbs" role="group" aria-label="Choose photo">${Array.from({length:n},(_,i)=>`<button type="button" class="thumbbtn${i?'':' on'}" data-i="${i}" aria-label="Show photo ${i+1}"><img alt="" src="${esc(src(i))}" data-fb="${esc(svg(p,i%3))}"></button>`).join('')}</div>`:''}`;
 document.querySelectorAll('.gal-zoom').forEach(b=>b.onclick=()=>lightbox(+b.dataset.i));
 function lightbox(i){let d=document.getElementById('lbox');if(!d){d=document.createElement('dialog');d.id='lbox';d.className='lbox';d.setAttribute('aria-label','Photo viewer');document.body.appendChild(d)}
  const show=k=>{i=(k+n)%n;d.innerHTML=`<div class="lbox-in"><figure class="lbox-fig"><img src="${esc(src(i))}" alt="${esc(alt(i))}">${lab(i)}</figure><div class="lbox-bar">${n>1?'<button type="button" class="btn ghost" data-l="-1" aria-label="Previous photo">‹ Prev</button>':''}<span>${i+1} / ${n}</span>${n>1?'<button type="button" class="btn ghost" data-l="1" aria-label="Next photo">Next ›</button>':''}<button type="button" class="btn" data-l="x">Close</button></div></div>`;
   d.querySelectorAll('[data-l]').forEach(b=>b.onclick=()=>b.dataset.l==='x'?d.close():show(i+ +b.dataset.l))};
  show(i);d.onclick=e=>{if(e.target===d)d.close()};if(d.showModal)d.showModal();else d.setAttribute('open','')}
 const tr=$('#gtrack');if(n<2)return;let cur=0;
 const mark=i=>{cur=i;document.querySelectorAll('.thumbbtn').forEach((x,j)=>x.classList.toggle('on',j===i));$('#gcount').textContent=(i+1)+' / '+n};
 const to=i=>{i=Math.max(0,Math.min(n-1,i));tr.scrollTo({left:i*tr.clientWidth,behavior:'smooth'});mark(i)};
 let raf=0;tr.addEventListener('scroll',()=>{cancelAnimationFrame(raf);raf=requestAnimationFrame(()=>{const i=Math.round(tr.scrollLeft/Math.max(1,tr.clientWidth));if(i!==cur)mark(i)})});
 document.querySelectorAll('.thumbbtn').forEach(b=>b.onclick=()=>to(+b.dataset.i));
 $('#gprev').onclick=()=>to(cur-1);$('#gnext').onclick=()=>to(cur+1);
 tr.addEventListener('keydown',e=>{if(e.key==='ArrowRight'){e.preventDefault();to(cur+1)}else if(e.key==='ArrowLeft'){e.preventDefault();to(cur-1)}})};
gallery(p.imageUrl?[p.imageUrl]:[],[p.imageLabel]);
if(window.CC&&window.CC.foodstore&&window.CC.foodstore.productPage)try{await window.CC.foodstore.productPage(document.querySelector('#p .buy'),p.id,p.vendorId)}catch(e){}
if(window.CC&&window.CC.building&&window.CC.building.productPage)try{await window.CC.building.productPage(document.querySelector('#p .buy'),p.id,p.vendorId)}catch(e){}
if(window.CC&&window.CC.automotive&&window.CC.automotive.productPage)try{await window.CC.automotive.productPage(document.querySelector('#p .buy'),p.id,p.vendorId)}catch(e){}
if(DATA.live&&window.CC.configured&&window.CC.reviews){(async()=>{try{const sb=await window.CC.client();let b=document.getElementById('rv-mount');if(!b){b=document.createElement('div');b.id='rv-mount';$('#p').after(b)}await window.CC.reviews.productMount(b,{sb,productId:p.id,vendorId:p.vendorId})}catch(e){}})()}
if(DATA.live){try{const sb=await window.CC.client();let r=await sb.from('product_images').select('url,position,photo_label').eq('product_id',p.id).order('position',{ascending:true});
 if(r.error&&/photo_label/.test(r.error.message||''))r=await sb.from('product_images').select('url,position').eq('product_id',p.id).order('position',{ascending:true});
 if(!r.error&&r.data&&r.data.length){const rows=r.data.filter(x=>/^https?:\/\//i.test(x.url));if(rows.length)gallery(rows.map(x=>x.url),rows.map(x=>x.photo_label))}}catch(e){}}
$('#add').onclick=()=>{const q=Math.max(1,Math.min(99,parseInt($('#qty').value)||1));addCart(p.id,q);$('#msg').innerHTML='Added to cart. <a href="cart.html">View cart</a>'};
// v1.23 item options: items with choices open the configurator; a locked set-menu item adds in one tap (the server fills in its choices)
if(p.hasOptions&&DATA.live&&window.CC.opts){const b=$('#add'),ql=$('#qty').closest('label');
 b.textContent='Choose options';if(ql)ql.hidden=true;
 window.CC.opts.shopInfo(await window.CC.client(),p.vendorId).then(m=>{const x=m[p.id];if(!x)return;
  if(!x.orderable){b.disabled=true;b.textContent='Not available right now';$('#msg').textContent='This item cannot be ordered right now.';return}
  {const pe=document.querySelector('#p .price');if(pe){pe.textContent=(x.preset_mode==='locked'?'':'from ')+xcd(x.start_price_xcd!=null?x.start_price_xcd:p.price)+' XCD';if(Number(x.save_xcd)>0){let b=document.querySelector('#p .psave');if(!b){b=document.createElement('p');b.className='psave';pe.insertAdjacentElement('afterend',b)}b.textContent='Save '+xcd(x.save_xcd)+' vs custom'}}}
  if(x.preset_mode==='locked'){b.textContent='Add set item';if(ql)ql.hidden=false}});
 b.onclick=async()=>{const m=await window.CC.opts.shopInfo(await window.CC.client(),p.vendorId),x=m[p.id]||{};
  if(x.preset_mode==='locked'&&!x.line_note_enabled){const q=Math.max(1,Math.min(99,parseInt($('#qty').value)||1));b.disabled=true;const r=await window.CC.opts.addPreset(p,q);b.disabled=false;$('#msg').innerHTML=r.error?esc(r.error.message):'Added to cart. <a href="cart.html">View cart</a>';return}
  window.CC.opts.open({productId:p.id,name:p.name,onDone:()=>{$('#msg').innerHTML='Added to cart. <a href="cart.html">View cart</a>'}})}}},
cart(){const VC=['#0b7285','#7a2e8e','#e8590c','#2f9e44','#c2255c','#1c7ed6'];
const LN=()=>C()&&C().lines?C().lines().filter(l=>DATA.products.some(p=>p.id===l.product_id)):[];
const draw=()=>{if(DATA&&!DATA.loadError)pruneCart(DATA.products);const c=getCart(),ids=Object.keys(c).filter(i=>DATA.products.some(p=>p.id===i)),lns=LN();const R=$('#cart');
if(!ids.length&&!lns.length){R.innerHTML=`<section class="cartempty"><div class="ce-art" aria-hidden="true"><svg viewBox="0 0 120 90"><path d="M8 70q26-14 52 0t52 0" stroke="#9fe3dc" stroke-width="4" fill="none"/><path d="M30 26h66l-8 30H40z" fill="#f4b942"/><path d="M22 18h10l10 40h44" stroke="#04202c" stroke-width="5" fill="none" stroke-linecap="round" stroke-linejoin="round"/><circle cx="46" cy="66" r="5" fill="#04202c"/><circle cx="82" cy="66" r="5" fill="#04202c"/></svg></div><h2>Your cart is empty</h2><p class="muted">Spices, crafts, fresh catch and island services are waiting in the Marketplace.</p><a class="btn" href="browse.html">Browse the Marketplace</a></section>`;return}
const groups={};ids.forEach(i=>{const p=DATA.products.find(x=>x.id===i);(groups[p.vendorId]=groups[p.vendorId]||[]).push(p)});
// v1.23 configured lines (options / special instructions): one row per line id, priced again by the server at checkout
lns.forEach(l=>{const p=DATA.products.find(x=>x.id===l.product_id);(groups[p.vendorId]=groups[p.vendorId]||[]).push({line:l,p})});
let sum=0,count=0;const vids=Object.keys(groups);
const lrow=({line:l,p})=>{const q=l.qty,u=l.unit!=null?l.unit:null,t=u!=null?u*q:0;sum+=t;count+=q;return `<li class="ci ci-cfg${l.ok===false?' ci-bad':''}"><a class="ci-img" href="product.html?id=${p.id}" tabindex="-1" aria-hidden="true">${img(p,0,'ci-ph')}</a>
 <div class="ci-main"><a class="ci-name" data-tr="product:${esc(p.id)}:name" href="product.html?id=${p.id}">${esc(p.name)}</a>${window.CC.optLine({summary:l.summary,note:l.note})}<span class="ci-unit">${u!=null?xcd(u)+' each':'Price worked out at checkout'}</span>${l.ok===false?`<span class="ci-prob" role="status">${esc(l.problem||'These choices are no longer available.')} Tap Edit to fix it.</span>`:''}${window.CC.opts?`<button type="button" class="ci-edit" data-ledit="${esc(l.lid)}">Edit</button>`:''}</div>
 <div class="ci-qty" role="group" aria-label="Quantity of ${esc(p.name)}"><button type="button" data-ldec="${esc(l.lid)}" aria-label="One less"${q<=1?' disabled':''}>−</button><input type="number" min="1" max="99" value="${q}" data-lid="${esc(l.lid)}" aria-label="Quantity"><button type="button" data-linc="${esc(l.lid)}" aria-label="One more"${q>=99?' disabled':''}>+</button></div>
 <b class="ci-tot">${u!=null?xcd(t):'–'}</b><button type="button" class="ci-rm" data-lrm="${esc(l.lid)}" aria-label="Remove ${esc(p.name)}" title="Remove">✕</button></li>`};
const row=p=>{if(p&&p.line)return lrow(p);const q=c[p.id],t=p.price*q;sum+=t;count+=q;return `<li class="ci"><a class="ci-img" href="product.html?id=${p.id}" tabindex="-1" aria-hidden="true">${img(p,0,'ci-ph')}</a>
 <div class="ci-main"><a class="ci-name" data-tr="product:${esc(p.id)}:name" href="product.html?id=${p.id}">${esc(p.name)}</a><span class="ci-unit">${xcd(p.price)} each</span></div>
 <div class="ci-qty" role="group" aria-label="Quantity of ${esc(p.name)}"><button type="button" data-dec="${p.id}" aria-label="One less"${q<=1?' disabled':''}>−</button><input type="number" min="1" max="99" value="${q}" data-id="${p.id}" aria-label="Quantity"><button type="button" data-inc="${p.id}" aria-label="One more"${q>=99?' disabled':''}>+</button></div>
 <b class="ci-tot">${xcd(t)}</b><button type="button" class="ci-rm" data-rm="${p.id}" aria-label="Remove ${esc(p.name)}" title="Remove">✕</button></li>`};
const body=vids.map((vid,k)=>{const v=vendor(vid);let vs=0;const items=groups[vid].map(p=>{const before=sum;const h=row(p);vs+=sum-before;return h}).join('');
 return `<section class="cgroup" data-vid="${esc(vid)}" style="--vc:${VC[k%VC.length]}"><div class="cg-head"><span class="cg-dot" aria-hidden="true">${esc((v.name||'?').slice(0,1))}</span><div><a href="vendor.html?id=${esc(vid)}">${esc(v.name)}</a><small>${groups[vid].length} item${groups[vid].length===1?'':'s'} · separate order</small></div><b>${xcd(vs)}</b></div><ul class="cilist">${items}</ul></section>`}).join('');
R.innerHTML=`<div class="cartlay"><div class="cartitems">${vids.length>1?`<p class="cg-info">Items from <b>${vids.length} businesses</b>: checkout places one order with each.</p>`:''}${body}</div>
<aside class="cartsum" aria-label="Order summary"><span class="kicker">Order summary</span><div class="cs-row"><span>Items</span><b>${count}</b></div><div class="cs-row"><span>Businesses</span><b>${vids.length}</b></div><div class="cs-row cs-sub"><span>Subtotal</span><b>${xcd(sum)} <small>XCD</small></b></div><div id="csdeal"></div><div id="cssave"></div>
<p class="cs-note">🛍️ Pickup only for now: <b>Delivery coming soon</b>. VAT (if the business charges it) is worked out at checkout.</p><p class="cs-note cs-test">💳 Pay the shop on pickup. Paying online by credit/debit card is coming soon.</p><p class="cs-note">⭐ Earn <b>${Math.floor(sum)} CC Points</b> when the shop marks your order collected (1 point per EC$1).</p>
<button class="btn cs-go" id="co">Checkout →</button><a class="cs-more" href="browse.html">← Continue shopping in the Marketplace</a><div id="conote"></div></aside></div>`;
const set=(id,q)=>{const c=getCart();c[id]=Math.max(1,Math.min(99,q));saveCart(c);draw();const f=document.querySelector(`input[data-id="${id}"]`);if(f)f.focus()};
R.querySelectorAll('input[data-id]').forEach(e=>e.onchange=()=>set(e.dataset.id,parseInt(e.value)||1));
R.querySelectorAll('[data-inc]').forEach(b=>b.onclick=()=>set(b.dataset.inc,(getCart()[b.dataset.inc]||1)+1));
R.querySelectorAll('[data-dec]').forEach(b=>b.onclick=()=>set(b.dataset.dec,(getCart()[b.dataset.dec]||1)-1));
R.querySelectorAll('[data-rm]').forEach(b=>b.onclick=()=>{const c=getCart();delete c[b.dataset.rm];saveCart(c);draw()});
const lq=(lid,q)=>{const r=C().updateLine(lid,Math.max(1,Math.min(99,q)));r.then(x=>{if(x&&x.error)alert(x.error.message);draw();const f=document.querySelector(`input[data-lid="${lid}"]`);if(f)f.focus()})};
const lcur=lid=>(C().lines().find(x=>x.lid===lid)||{qty:1}).qty;
R.querySelectorAll('input[data-lid]').forEach(e=>e.onchange=()=>lq(e.dataset.lid,parseInt(e.value)||1));
R.querySelectorAll('[data-linc]').forEach(b=>b.onclick=()=>lq(b.dataset.linc,lcur(b.dataset.linc)+1));
R.querySelectorAll('[data-ldec]').forEach(b=>b.onclick=()=>lq(b.dataset.ldec,lcur(b.dataset.ldec)-1));
R.querySelectorAll('[data-lrm]').forEach(b=>b.onclick=async()=>{await C().removeLines([b.dataset.lrm]);draw()});
R.querySelectorAll('[data-ledit]').forEach(b=>b.onclick=()=>{const l=C().lines().find(x=>x.lid===b.dataset.ledit);if(l)window.CC.opts.open({productId:l.product_id,line:l,onDone:draw})});
const cartPlain=()=>{let n=0;ids.forEach(i=>{const p=DATA.products.find(x=>x.id===i);if(p)n+=Number(p.price)*(Number(c[i])||0)});return Math.round(n*100)/100};
const paintCartSave=(lines,deal)=>{const mer=window.CC.cartMerchandise?window.CC.cartMerchandise(lines):{regular:0,subtotal:0};const plain=cartPlain();const regular=Math.round((mer.regular+plain)*100)/100;const charged=Math.round((mer.subtotal+plain)*100)/100;const save=Math.round((regular-charged+Number(deal||0))*100)/100;const sbx=$('#cssave');if(sbx)sbx.innerHTML=save>0&&window.CC.youSavedText?`<div class="cs-row cs-save"><span>${window.CC.youSavedText(save,regular)}</span></div>`:''};
 paintCartSave(lns,0);dealPreview(ids,c,lns);
$('#co').onclick=()=>{if(DATA.live){location.href='checkout.html'}else $('#conote').innerHTML='<div class="notice"><strong>Ordering needs accounts, which are not switched on in this preview.</strong><br>In live mode you sign in, place your order for pickup and pay the shop when you collect it. Paying online by card and delivery are coming soon.</div>'}};
// v1.24 deals (Pizzeria Phase 3): ask the server which shop deals this cart gets (display only: checkout works it out again)
let dseq=0;const dealPreview=async(ids,c,lns)=>{if(!DATA.live||!window.CC.configured||!(ids.length+lns.length))return;const my=++dseq;
 let r;try{const sb=await window.CC.client();if(!sb)return;r=await sb.rpc('cart_deal_preview',{p_cart:ids.map(i=>({product_id:i,quantity:c[i]})).concat(lns.map(l=>Object.assign({product_id:l.product_id,quantity:l.qty},l.selections?{selections:l.selections}:{},l.note?{note:l.note}:{})))})}catch(e){return}
 if(my!==dseq||!r||r.error||!Array.isArray(r.data)||!r.data.length)return;const R=$('#cart');let tot=0;
 r.data.forEach(d=>{const g=R.querySelector(`.cgroup[data-vid="${window.CSS&&CSS.escape?CSS.escape(d.vendor_id):d.vendor_id}"]`);if(!g)return;tot+=Number(d.amount)||0;
  g.insertAdjacentHTML('beforeend',`<div class="cg-deal" role="status"><span>🏷️ Deal: ${esc(d.label||'Shop deal')}</span><b>- ${xcd(d.amount)}</b></div>`)});
 const box=$('#csdeal');if(box&&tot>0)box.innerHTML=`<div class="cs-row cs-deal"><span>Deals</span><b>- ${xcd(tot)}</b></div><p class="cs-note">Deals are applied at checkout. Deals and promo codes don't add up: checkout keeps whichever saves you more.</p>`;
 let plain=0;(ids||[]).forEach(i=>{const p=DATA.products.find(x=>x.id===i);if(p)plain+=Number(p.price)*(Number(c[i])||0)});const mer=window.CC.cartMerchandise?window.CC.cartMerchandise(lns):{regular:0,subtotal:0};const regular=Math.round((mer.regular+plain)*100)/100;const charged=Math.round((mer.subtotal+plain)*100)/100;const save=Math.round((regular-charged+tot)*100)/100;const sbx=$('#cssave');if(sbx)sbx.innerHTML=save>0&&window.CC.youSavedText?`<div class="cs-row cs-save"><span>${window.CC.youSavedText(save,regular)}</span></div>`:'';};
draw();addEventListener('storage',e=>{if(e.key===KEY||e.key==='cconnect_cart_lines_v1')draw()})},
async checkout(){
const root=$('#co');
const payNote='<div class="notice"><strong>Two ways to pay:</strong> pay the shop on pickup, or pay online by credit/debit card (coming soon). <b>Delivery coming soon</b>: every order is pickup for now. Orders placed here earn <b>CC Points</b> (1 point per EC$1) once the shop marks them collected, or when your card payment goes through: rewards, not money.</div>';
if(!window.CC.configured||!DATA.live){root.innerHTML='<div class="notice"><strong>Ordering is not switched on in this sample preview.</strong> Accounts and orders need the live Supabase database. <a href="browse.html">Back to browsing</a></div>'+payNote;return}
const user=await window.CC.getUser();
if(!user){location.href='login.html?next=checkout.html';return}
const sb=await window.CC.client();
if(DATA&&!DATA.loadError)pruneCart(DATA.products);
const c=getCart(),ids=Object.keys(c).filter(i=>DATA.products.some(p=>p.id===i));
const lns=C()&&C().lines?C().lines().filter(l=>DATA.products.some(p=>p.id===l.product_id)):[];
if(!ids.length&&!lns.length){root.innerHTML='<div class="notice">Your cart is empty. <a href="browse.html">Browse products</a></div>';return}
const lines=ids.map(i=>({p:DATA.products.find(x=>x.id===i),q:c[i]})).concat(lns.map(l=>({p:DATA.products.find(x=>x.id===l.product_id),q:l.qty,l})));
// v1.23: a configured line shows its choices; its price is the server's (checkout_quote), the cached one is only a first guess
const amt=l=>l.l?(l.l.unit!=null?l.l.unit*l.q:0):l.p.price*l.q;
const lname=l=>`${l.q} × <span data-tr="product:${esc(l.p.id)}:name">${esc(l.p.name)}</span>${l.l?window.CC.optLine({summary:l.l.summary,note:l.l.note}):''}`;
const byV={};lines.forEach(l=>{(byV[l.p.vendorId]=byV[l.p.vendorId]||[]).push(l)});
let total=0;
const summary=Object.entries(byV).map(([vid,ls])=>{const sub=ls.reduce((a,l)=>a+amt(l),0);total+=sub;
return `<div class="osum"><h3>${esc(vendor(vid).name)}</h3>${ls.map(l=>`<div class="oline"><span>${lname(l)}</span><span>${l.l&&l.l.unit==null?'–':xcd(amt(l))}</span></div>`).join('')}<div class="oline sub"><span>Subtotal</span><span>${xcd(sub)}</span></div>${(()=>{const mer=window.CC.cartMerchandise?window.CC.cartMerchandise(ls.map(l=>l.l||l)):{regular:sub,savings:0};return mer.savings>0&&window.CC.youSavedText?`<div class="oline save"><span>${window.CC.youSavedText(mer.savings,mer.regular)}</span><span></span></div>`:''})()}</div>`}).join('');
const nv=Object.keys(byV).length;
let totalCents=Math.round(total*100),camp=null;
// v1.20: customers pay shops only on pickup or online by card. The customer wallet is retired (wal stays null) and delivery is paused unless FL.delivery_enabled.
const FL=await window.CC.flags();const wal=null;const PG=window.CC.payments;const DEL=FL.delivery_enabled===true,CARD=!!PG&&PG.enabled(FL);
const payKey=window.CC.uuid();
let prof={};try{const r=await sb.from('profiles').select('full_name,phone,address').eq('id',user.id).maybeSingle();prof=r.data||{}}catch(e){}
// v1.5: per-vendor pickup/delivery + delivery fee + tax, all worked out by the server (checkout_quote). If tax_delivery.sql has not been run, opts stays null and the old single pickup/delivery choice is used.
let opts=null;try{const vr=await sb.rpc('vendor_checkout_options',{p_vendor_ids:Object.keys(byV)});if(!vr.error&&Array.isArray(vr.data)&&vr.data.length===Object.keys(byV).length)opts=Object.fromEntries(vr.data.map(x=>[x.vendor_id,x]))}catch(e){}
if(opts&&!DEL)Object.values(opts).forEach(o=>{o.pickup_enabled=true;o.delivery_enabled=false});
const plan={};if(opts)Object.keys(byV).forEach(v=>{plan[v]={fulfilment:opts[v].pickup_enabled?'pickup':'delivery',area:''}});
// v1.25: shops with several storefronts: choose which one the order is for (default: the one last looked at, else the main one)
let sfo={};if(opts){try{const sr=await sb.rpc('shop_storefronts',{p_vendor_ids:Object.keys(byV)});if(!sr.error&&Array.isArray(sr.data))sr.data.forEach(x=>{if((x.storefronts||[]).length>1)sfo[x.vendor_id]=x.storefronts})}catch(e){}}
const sfSells=(s,vid)=>!Array.isArray(s.product_ids)||byV[vid].every(l=>s.product_ids.includes(l.p.id));
const sfNote=s=>s?[[s.location_name,s.address].filter(Boolean).join(', '),s.pickup_note].filter(Boolean).join(' · '):'';
const sfBlock=vid=>{const L=sfo[vid];if(!L)return '';const ok=L.filter(s=>sfSells(s,vid)),want=sfPick.get(vid),def=(ok.find(s=>s.id===want)||ok.find(s=>s.is_primary)||ok[0]||{}).id;
 return `<label class="sfpick">Storefront <small>(where you collect it, or where a delivery comes from)</small><select id="sf_${esc(vid)}">${L.map(s=>`<option value="${esc(s.id)}"${s.id===def?' selected':''}${sfSells(s,vid)?'':' disabled'}>${esc(s.name)}${s.location_name?' · '+esc(s.location_name):''}${sfSells(s,vid)?'':' (does not sell everything in your cart)'}</option>`).join('')}</select><small class="muted sfnote" id="sfn_${esc(vid)}">${esc(sfNote(L.find(s=>s.id===def)))}</small></label>`};
const feeText=o=>{const z=o.delivery_zones||[];let t=o.delivery_model==='zones'&&z.length?'Fee depends on your area (from '+xcd(Math.min(...z.map(a=>Number(a.fee))))+')':(Number(o.delivery_flat_fee)>0?'Delivery fee '+xcd(o.delivery_flat_fee):'No delivery fee set by the vendor');if(o.free_over_xcd!=null)t+=', free on orders of '+xcd(o.free_over_xcd)+' or more';return t};
const fulBlock=vid=>{const o=opts[vid],both=o.pickup_enabled&&o.delivery_enabled,zs=o.delivery_model==='zones'?(o.delivery_zones||[]):[];
 return `<div class="vful" data-v="${esc(vid)}"><h3>${esc(vendor(vid).name)}</h3>${both?`<label class="chk opt"><input type="radio" name="ful_${esc(vid)}" value="pickup" checked> <span><b>Pickup</b><small>Collect it yourself. Free. Pay on pickup.</small></span></label>
<label class="chk opt"><input type="radio" name="ful_${esc(vid)}" value="delivery"> <span><b>Delivery</b><small>${esc(feeText(o))}. Pay on delivery.</small></span></label>`:`<p class="muted">${!DEL?'<b>Pickup</b> (free). Collect it from the shop. <span class="soon">Delivery coming soon.</span>':o.pickup_enabled?'This vendor offers <b>pickup only</b> (free).':'This vendor offers <b>delivery only</b>. '+esc(feeText(o))+'. Pay on delivery.'}</p>`}
${sfBlock(vid)}<label class="areal" data-area="${esc(vid)}" hidden>Delivery area *<select id="area_${esc(vid)}"><option value="">Choose your area…</option>${zs.map(z=>`<option value="${esc(z.name)}">${esc(z.name)} (${xcd(z.fee)})</option>`).join('')}</select></label></div>`};
root.innerHTML=`<div class="co-grid"><form id="cof" class="formcard" novalidate>
${opts?Object.keys(byV).map(fulBlock).join(''):`<fieldset><legend>How do you want it?</legend>
<label class="chk opt"><input type="radio" name="ful" value="pickup" checked> <span><b>Pickup</b><small>Collect from the shop.</small></span></label>
${DEL?`<label class="chk opt"><input type="radio" name="ful" value="delivery"> <span><b>Delivery</b><small>The shop brings it to you. Any delivery fee is agreed with the shop.</small></span></label>`:'<p class="muted soon">Delivery coming soon.</p>'}</fieldset>`}
<fieldset id="payf"><legend>How do you want to pay?</legend>
<label class="chk opt"><input type="radio" name="pay" value="pickup" checked> <span><b>Pay on pickup</b><small>Pay the shop when you collect your order (cash or card at the counter, as the shop accepts).</small></span></label>
<label class="chk opt${CARD?'':' off'}"><input type="radio" name="pay" value="card"${CARD?'':' disabled'}> <span><b>Pay online by credit/debit card</b><small>${CARD?(PG.provider.test?'TEST MODE – no real money. Pay now with a test card.':'Pay securely by card now.'):'Coming soon.'}</small></span></label>
${CARD?`<div id="cardbox" hidden>${PG.formHtml()}</div>`:''}</fieldset>
 ${wal?`<fieldset id="payw"><legend>How do you want to pay?</legend>
<label class="chk opt"><input type="radio" name="pay" value="cash" checked> <span><b>Pay the vendor myself</b><small>Cash or as agreed, when you collect or receive your order.</small></span></label>
<label class="chk opt"><input type="radio" name="pay" value="wallet"> <span><b>Pay with wallet (test)</b><small>Test balance: <b id="wbal">${window.CC.cents(wal.balance_cents)}</b>. Order total <b id="wtot">${window.CC.cents(totalCents)}</b>.</small></span></label>
<div id="wnote" class="notice" hidden>${window.CC.TESTBANNER}<span id="wnt"></span></div></fieldset>`:''}
<div class="codebox"><label for="cpc">Promo code (optional)</label><div class="coderow"><input id="cpc" maxlength="20" autocapitalize="characters" autocomplete="off" placeholder="Enter a code"><button type="button" class="btn alt" id="cpa">Apply</button></div><div id="cpm" class="notice" role="status" hidden></div></div>
<label>Your name<input id="cn" maxlength="80" autocomplete="name" value="${esc(prof.full_name||'')}"></label>
<label>Contact phone *<input id="cp" type="tel" maxlength="30" autocomplete="tel" required value="${esc(prof.phone||'')}"></label>
<label id="adl" hidden>Delivery address *<textarea id="ca" rows="3" maxlength="300">${esc(prof.address||'')}</textarea></label>
<label>Notes for the vendor (optional)<textarea id="cnote" rows="2" maxlength="500"></textarea></label>
<div id="cm" class="notice" role="alert" hidden></div>
<button class="btn" id="cgo">Place order</button></form>
<aside class="ordsum"><h2>Order summary</h2><div id="sumbox">${summary}</div><div class="oline disc" id="discline" hidden><span id="disclbl">Promo discount</span><span id="discamt"></span></div><div class="oline total"><span>Total</span><span id="totamt">${xcd(total)} XCD</span></div>
${nv>1?`<p class="muted">Your cart has items from ${nv} vendors, so it becomes ${nv} separate orders, one per vendor.</p>`:''}
<p class="muted">${opts?'Tax is worked out by the server and shown above. They are re-checked when you place the order.':'Prices are re-checked by the server when you place the order.'}</p>${CARD?payNote.replace('(coming soon)','(TEST MODE – no real money)'):payNote}<p><a href="cart.html">Edit cart</a></p></aside></div>`;
const f=$('#cof'),m=$('#cm');
if(window.CC&&window.CC.foodstore&&window.CC.foodstore.checkout)try{await window.CC.foodstore.checkout(f)}catch(e){}
if(window.CC&&window.CC.building&&window.CC.building.checkout)try{await window.CC.building.checkout(f)}catch(e){}
if(window.CC&&window.CC.automotive&&window.CC.automotive.checkout)try{await window.CC.automotive.checkout(f)}catch(e){}
const susp=await window.CC.acctStatus(sb);if(susp.suspended){m.className='notice err';m.textContent=susp.message+' You cannot place orders right now.';m.hidden=false;$('#cgo').disabled=true;$('#cgo').dataset.susp='1'}
const cleanErr=t=>String(t||'').replace(/^(DELIVERY_PAUSED|CARD_COMING_SOON|WALLET_RETIRED|SHOP_CLOSED|STOREFRONT):\s*/,'').replace(/^ACCOUNT_SUSPENDED:\s*/,'').replace(/^VENDOR_UNAVAILABLE:\s*/,'Sorry, one of the businesses in your cart is not taking orders right now. Remove its items and try again. ');
const payWallet=()=>!!wal&&f.pay&&f.pay.value==='wallet';
const fsFill=p=>{Object.keys(byV).forEach(v=>{p[v]=p[v]||{fulfilment:'pickup',area:''};const sl=f.querySelector('#fs_slot_'+v)||f.querySelector('#bs_slot_'+v)||f.querySelector('#au_slot_'+v);if(sl&&sl.value)p[v].pickup_slot_start=sl.value;else delete p[v].pickup_slot_start;const ag=f.querySelector('#fs_agree_'+v);if(ag)p[v].weight_agree=ag.checked?'true':'false';const av=f.querySelector('#au_veh_'+v);if(av){delete p[v].vehicle_id;delete p[v].vehicle;if(av.value&&av.value!=='__cur')p[v].vehicle_id=av.value;else if(av.value==='__cur'){try{const cv=JSON.parse(sessionStorage.getItem('cc_auto_vehicle')||'null');if(cv&&cv.vehicle_id)p[v].vehicle_id=cv.vehicle_id;else if(cv)p[v].vehicle={make_id:cv.make_id,model_id:cv.model_id,year:cv.year,engine:cv.engine}}catch(e){}}}const af=f.querySelector('#au_fit_'+v);if(af)p[v].fit_confirm=af.checked?'true':'false'})};
const planFrom=()=>{if(!opts){fsFill(plan);return}Object.keys(byV).forEach(v=>{const r=f.querySelector('input[name="ful_'+v+'"]:checked');plan[v].fulfilment=r?r.value:(opts[v].pickup_enabled?'pickup':'delivery');const sel=f.querySelector('#area_'+v);plan[v].area=sel?sel.value:'';const sp=f.querySelector('#sf_'+v);if(sp&&sp.value)plan[v].storefront_id=sp.value;else delete plan[v].storefront_id});fsFill(plan)};
const anyDel=()=>opts?Object.values(plan).some(p=>p.fulfilment==='delivery'):(f.ful&&f.ful.value==='delivery');
const payWay=()=>{const r=f.querySelector('input[name="pay"]:checked');return r?r.value:'pickup'};
const syncUI=()=>{planFrom();$('#adl').hidden=!anyDel();if(opts)Object.keys(byV).forEach(v=>{const a=f.querySelector('[data-area="'+v+'"]');if(a)a.hidden=!(plan[v].fulfilment==='delivery'&&opts[v].delivery_model==='zones'&&(opts[v].delivery_zones||[]).length>0)});
 if(CARD){const cb=$('#cardbox');if(cb){cb.hidden=payWay()!=='card';if(PG.bind)PG.bind(cb)}$('#cgo').textContent=payWay()==='card'?'Place order and pay by card':'Place order'}
 if(wal){const w=$('#wnote');w.hidden=!payWallet();if(payWallet()){const short=Number(wal.balance_cents)<totalCents;$('#wnt').innerHTML=short?' Your test balance is too low for this order. <a href="wallet.html">Add play money in your wallet</a>, then come back.':' Your order is placed and paid straight away from your test wallet. No real money is used.'}$('#cgo').textContent=payWallet()?'Place order and pay with test wallet':'Place order';const wo=$('#wtot');if(wo)wo.textContent=window.CC.cents(totalCents)}};
let qseq=0;
let lastQ=null;const renderSummary=q=>{lastQ=q;totalCents=Math.round(Number(q.grand_total_xcd)*100);
 $('#sumbox').innerHTML=q.orders.map(x=>{const ls=lines.filter(l=>l.p.vendorId===x.vendor_id);
  const sl=Array.isArray(x.lines)?x.lines:null;
  return `<div class="osum"><h3>${esc(x.vendor_name)} <span class="ft">· ${x.fulfilment==='delivery'?'delivery':'pickup'}</span></h3>${sl?sl.map(y=>`<div class="oline${y.ok===false?' bad':''}"><span>${Number(y.qty)} × ${esc(y.name)}${window.CC.optLine({summary:y.configured?y.summary:'',note:y.note})}${y.ok===false?`<span class="qerr">${esc(y.error||'Check this item')}</span>`:''}</span><span>${y.ok===false?'–':xcd(y.line_total_xcd)}</span></div>`).join(''):ls.map(l=>`<div class="oline"><span>${lname(l)}</span><span>${xcd(amt(l))}</span></div>`).join('')}
  <div class="oline sub"><span>Subtotal</span><span>${xcd(x.subtotal_xcd)}</span></div>
  ${Number(x.discount_xcd)>0?`<div class="oline disc"><span>${x.discount_source==='deal'?'Deal: '+esc(x.discount_label||''):'Promo '+esc(x.discount_label||camp&&camp.code||'')}</span><span>- ${xcd(x.discount_xcd)}</span></div>`:''}
  ${Number(x.savings_xcd)>0&&window.CC.youSavedText?`<div class="oline save"><span>${window.CC.youSavedText(x.savings_xcd,x.regular_subtotal_xcd)}</span><span></span></div>`:''}
  ${x.discount_note?`<p class="dnote" role="status">${esc(x.discount_note)} Deals and codes do not add up: you get the better one.</p>`:''}
  ${x.fulfilment==='delivery'?`<div class="oline"><span>Delivery fee${x.delivery_area?' ('+esc(x.delivery_area)+')':''}</span><span>${Number(x.delivery_fee_xcd)?xcd(x.delivery_fee_xcd):'Free'}</span></div>`:''}
  ${Number(x.tax_rate_pct)>0?`<div class="oline${x.tax_inclusive?' info':''}"><span>${x.tax_inclusive?'Includes VAT':'VAT'} (${Number(x.tax_rate_pct)}%)</span><span>${xcd(x.tax_xcd)}</span></div>`:''}
  ${x.error?`<div class="qerr" role="status">${esc(x.error)}</div>`:''}
  <div class="oline vtot"><span>${q.orders.length>1?'Order total':'Total'}</span><span>${xcd(x.total_xcd)}</span></div></div>`}).join('');
 $('#totamt').textContent=xcd(q.grand_total_xcd)+' XCD';syncUI();
 if(Number(q.line_errors)>0){say('Some items in your cart need fixing (marked above). Go back to your cart and tap Edit, or remove them.');$('#cgo').disabled=true}else if(!$('#cgo').dataset.susp){if(m.textContent.startsWith('Some items in your cart need fixing'))say('');$('#cgo').disabled=false}};
const refreshQuote=async()=>{if(!opts)return;planFrom();const my=++qseq;$('#sumbox').classList.add('qwait');
 const r=await sb.rpc('checkout_quote',{p_cart:cartJson(),p_plan:plan,p_campaign_code:camp?camp.code:null});
 if(my!==qseq)return;$('#sumbox').classList.remove('qwait');
 if(r.error||!r.data){say('Could not work out the totals: '+cleanErr((r.error&&r.error.message)||'try again')+'.');return}
 if(r.data.code_error&&camp){camp=null;const pm=$('#cpm');pm.className='notice err';pm.textContent=r.data.code_error;pm.hidden=false}
 renderSummary(r.data)};
const sync=()=>{syncUI();refreshQuote()};
f.addEventListener('change',e=>{const t=e.target||{};if((t.id||'').startsWith('sf_')){const vid=t.id.slice(3);sfPick.set(vid,t.value);const n=f.querySelector('#sfn_'+vid);if(n)n.textContent=sfNote((sfo[vid]||[]).find(s=>s.id===t.value))}});
f.addEventListener('change',e=>{const t=e.target||{};if(opts&&((t.name||'').startsWith('ful_')||(t.id||'').startsWith('area_')))sync();else syncUI()});syncUI();
const say=t=>{m.className='notice err';m.textContent=t;m.hidden=!t};
const cartJson=()=>lines.map(l=>l.l?Object.assign({product_id:l.p.id,quantity:l.q},l.l.selections?{selections:l.l.selections}:{},l.l.note?{note:l.l.note}:{},l.l.weight?{weight:l.l.weight}:{}):({product_id:l.p.id,quantity:l.q}));
const setCamp=(c,msg,bad)=>{camp=c;const pm=$('#cpm');pm.className='notice'+(bad?' err':c?' ok':'');pm.textContent=msg||'';pm.hidden=!msg;
 if(opts){refreshQuote();return}
 const disc=c?Number(c.discount_xcd)||0:0;totalCents=Math.round((total-disc)*100);
 $('#discline').hidden=!(c&&disc>0);if(c&&disc>0){$('#disclbl').textContent='Promo '+c.code+(c.discount_pct!=null?' ('+Number(c.discount_pct)+'% off '+c.vendor_name+')':'');$('#discamt').textContent='- '+xcd(disc)+' XCD'}
 $('#totamt').textContent=xcd(total-disc)+' XCD';document.querySelectorAll('.cotot').forEach(e=>{e.textContent=window.CC.cents(totalCents)});if(typeof syncUI==='function')syncUI()};
$('#cpc').oninput=()=>{if(camp)setCamp(null,'')};
$('#cpa').onclick=async()=>{const code=$('#cpc').value.trim();if(!code){setCamp(null,'Type a code first.',true);return}
 const b=$('#cpa');b.disabled=true;const r=await sb.rpc('check_campaign_code',{p_code:code,p_cart:cartJson()});b.disabled=false;
 if(r.error){setCamp(null,/Could not find the function|schema cache/.test(r.error.message||'')?'Promo codes are not switched on yet.':(r.error.message||'Could not check that code.'),true);return}
 if(!r.data||!r.data.ok){setCamp(null,(r.data&&r.data.error)||'That code is not valid.',true);return}
 const c=Object.assign({code:code.toUpperCase().replace(/\s+/g,'')},r.data);
 setCamp(c,Number(c.discount_xcd)>0?'Code '+c.code+' applied: you save '+xcd(c.discount_xcd)+' XCD on '+c.vendor_name+'.':'Code '+c.code+' accepted ('+c.name+'). No discount, it just tells the vendor which promotion you came from.')};

if(opts)refreshQuote();
f.onsubmit=async e=>{e.preventDefault();say('');planFrom();
 const ful=anyDel()?'delivery':'pickup',ph=$('#cp').value.trim(),ad=$('#ca').value.trim();
 if(opts){for(const v of Object.keys(byV)){if(plan[v].fulfilment==='delivery'&&opts[v].delivery_model==='zones'&&(opts[v].delivery_zones||[]).length&&!plan[v].area){say('Please choose a delivery area for '+vendor(v).name+'.');const sl=f.querySelector('#area_'+v);if(sl)sl.focus();return}}}
 if(ph.length<7){say('Please enter a contact phone number the vendor can reach.');$('#cp').focus();return}
 if(ful==='delivery'&&ad.length<5){say('Please enter your delivery address.');$('#ca').focus();return}
 if(payWallet()&&Number(wal.balance_cents)<totalCents){say('Your test wallet balance ('+window.CC.cents(wal.balance_cents)+') is lower than the order total ('+window.CC.cents(totalCents)+'). Add play money in your wallet first.');return}
 if(payWallet()){const qs=(lastQ&&lastQ.orders)||[];const vat=qs.reduce((t,x)=>t+(Number(x.tax_rate_pct)>0?Math.round(Number(x.tax_xcd)*100):0),0);
  const go=await window.CC.confirmPay({title:'Place order and pay',amountCents:totalCents,balanceCents:Number(wal.balance_cents),
   vat:vat>0?(qs.every(x=>x.tax_inclusive||!(Number(x.tax_rate_pct)>0))?'Includes VAT: ':'VAT: ')+window.CC.cents(vat):'',
   rows:[['Vendor'+(qs.length>1?'s':''),qs.length?qs.map(x=>x.vendor_name).join(', '):Object.keys(byV).map(id=>(DATA.vendors.find(v=>v.id===id)||{name:'Vendor'}).name).join(', ')],['Order number','Given when the order is placed'],['Paid from','Your test wallet']],confirmText:'Confirm pay'});
  if(!go)return}
 let tok=null;if(payWay()==='card'){tok=PG.read(f);if(tok.error){say(tok.error);return}}
 const btn=$('#cgo');btn.disabled=true;btn.textContent='Placing order…';
 const oargs={p_cart:cartJson(),p_fulfilment:ful,p_contact_phone:ph,p_delivery_address:ful==='delivery'?ad:null,p_notes:$('#cnote').value.trim()||null,p_contact_name:$('#cn').value.trim()||null};
 const typed=$('#cpc').value.trim();
 // v1.20: place_order_v2 (financial_v2.sql) checks pickup/card on the server. Before that file runs, fall back to the old RPCs (pay on pickup only).
 const vplan=opts?plan:Object.fromEntries(Object.keys(byV).map(v=>[v,{fulfilment:ful,area:''}]));if(typeof fsFill==='function')fsFill(vplan);
 let r=await sb.rpc('place_order_v2',{p_cart:oargs.p_cart,p_plan:vplan,p_contact_phone:ph,p_notes:oargs.p_notes,p_contact_name:oargs.p_contact_name,p_campaign_code:typed||null,p_payment:payWay(),p_delivery_address:ful==='delivery'?ad:null});
 if(r.error&&/Could not find the function|schema cache/.test(r.error.message||'')&&payWay()==='pickup')r=opts?await sb.rpc('place_order_plan',{p_cart:oargs.p_cart,p_plan:plan,p_contact_phone:ph,p_delivery_address:ful==='delivery'?ad:null,p_notes:oargs.p_notes,p_contact_name:oargs.p_contact_name,p_campaign_code:typed||null}):typed?await sb.rpc('place_order_with_code',{...oargs,p_campaign_code:typed}):await sb.rpc('place_order',oargs);
 if(r.error&&/Could not find the function|schema cache/.test(r.error.message||'')&&payWay()==='card'){say('Paying online by card is coming soon. Choose pay on pickup for now.');btn.disabled=false;btn.textContent='Place order';return}
 if(r.error){say(typed&&/Could not find the function|schema cache/.test(r.error.message||'')?'Promo codes are not switched on yet. Clear the code to place the order.':cleanErr(r.error.message||'Could not place the order.'));btn.disabled=false;if(/ACCOUNT_SUSPENDED/.test(r.error.message||''))btn.disabled=true;else sync();return}
 if(r.data&&!Array.isArray(r.data)&&r.data.error){say(r.data.throttled?r.data.error:r.data.error+' Fix or clear the promo code and try again.');btn.disabled=false;sync();return}
 const ordered=Object.keys(getCart());if(C()){await C().removeMany(ordered);if(lns.length&&C().removeLines)await C().removeLines(lns.map(l=>l.lid))}else saveCart({});
 try{const up={};if(!prof.phone)up.phone=ph;if(!prof.full_name&&$('#cn').value.trim())up.full_name=$('#cn').value.trim();if(ful==='delivery'&&!prof.address)up.address=ad;if(Object.keys(up).length)await sb.from('profiles').update(up).eq('id',user.id)}catch(e){}
 const os=r.data||[];
 let paidMsg='',payErr='';
 const fl=opts?os.map(o=>o.fulfilment):[ful];const payWhen=fl.every(x=>x==='delivery')?'delivery':fl.every(x=>x==='pickup')?'pickup':'pickup or delivery';
 if(payWallet()){const pr=await sb.rpc('pay_orders',{p_order_ids:os.map(o=>o.id),p_idempotency_key:payKey});if(pr.error)payErr=cleanErr(pr.error.message)||'The payment did not go through.';else paidMsg='Paid from your test wallet.'}
 const done=cardMsg=>{root.innerHTML=`<div class="confirm"><div class="tick" aria-hidden="true">✓</div><h2>Thank you! Your order${os.length>1?'s are':' is'} placed.</h2>
 ${cardMsg?cardMsg:paidMsg?window.CC.TESTBANNER+'<p><b>'+paidMsg+'</b> This was play money, so no real funds moved.</p>':payErr?'<div class="notice err">Your order was placed but the test payment failed: '+esc(payErr)+'. You can pay it from your order page, or pay the vendor on '+payWhen+'.</div>':payWay()==='card'?'<p>You chose to pay online by card. You will be asked to complete the card payment before the shop prepares your order. CC Points are added once the card payment goes through.</p>':'<p>'+(payWhen==='delivery'?'Pay the shop when your order is delivered.':payWhen==='pickup'?'Pay the shop when you collect your order.':'Pay each shop when you collect or receive your order.')+' No online payment is taken. You earn CC Points once the shop marks it collected.</p>'}
 <div class="ordnums">${os.map(o=>`<a class="ordnum" href="dashboard-consumer.html?order=${esc(o.id)}"><b>${esc(o.order_number)}</b><span>${esc(o.vendor_name)} · ${xcd(o.total_xcd)}${Number(o.delivery_fee_xcd)>0?' · incl. delivery '+xcd(o.delivery_fee_xcd):''}${o.tax_xcd!=null&&Number(o.tax_xcd)>0?' · VAT '+xcd(o.tax_xcd):''}</span></a>`).join('')}</div>
 <p>The vendor will confirm your order soon. Follow its progress in your dashboard.</p>
 <a class="btn" href="dashboard-consumer.html">View my orders</a> <a class="btn ghost" href="browse.html">Keep shopping</a></div>`;window.scrollTo(0,0)};

 // v1.20 card checkout: the orders exist (unpaid, pay_card_online); now the card gateway takes the payment
 const cardFlow=async(t,key)=>{const pr=await PG.pay(sb,os.map(o=>o.id),t,key);PG.wipe(root);
  const res=pr.error?os.map(o=>({order_id:o.id,order_number:o.order_number,status:'failed',message:cleanErr(pr.error.message)})):(pr.data||[]);
  const bad=res.filter(x=>x.status!=='paid'&&x.status!=='partially_refunded'&&x.status!=='refunded');
  if(!bad.length){const x=res[0]||{};done((PG.provider.test?'<div class="testbanner paytest" role="note"><b>TEST MODE – no real money.</b></div>':'')+'<p class="cardok"><b>Paid by card: '+esc(PG.BRAND[x.brand]||'Card')+' •••• '+esc(x.last4||'')+'.</b> The shop has your payment. You earn CC Points once the shop marks your order completed.</p>');return}
  root.innerHTML=`<div class="confirm cardfail"><div class="tick bad" aria-hidden="true">!</div><h2>Your order${os.length>1?'s are':' is'} placed, but the card payment did not go through</h2>
   <div class="notice err" role="alert" id="cfmsg">${esc(bad[0].message||'The card was declined.')}</div>
   <div class="ordnums">${os.map(o=>`<span class="ordnum"><b>${esc(o.order_number)}</b><span>${esc(o.vendor_name)} · ${xcd(o.total_xcd)}</span></span>`).join('')}</div>
   <form id="cfretry" class="formcard" novalidate><h3>Try another card</h3>${PG.formHtml()}<button class="btn" id="cfgo">Pay ${xcd(os.reduce((a,o)=>a+Number(o.total_xcd),0))} by card</button></form>
   <p>or <button type="button" class="btn ghost" id="cfpick">Pay on pickup instead</button></p></div>`;window.scrollTo(0,0);
  const rf=$('#cfretry');if(PG.bind)PG.bind(rf);rf.onsubmit=async e=>{e.preventDefault();const t2=PG.read(rf);if(t2.error){$('#cfmsg').textContent=t2.error;return}$('#cfgo').disabled=true;await cardFlow(t2,window.CC.uuid())};
  $('#cfpick').onclick=async()=>{const r=await PG.toPickup(sb,bad.map(x=>x.order_id));if(r.error){$('#cfmsg').textContent=cleanErr(r.error.message);return}done('<p>Switched to <b>pay on pickup</b>. Pay the shop when you collect your order. No card payment was taken.</p>')}};
 if(tok){await cardFlow(tok,payKey);return}
 done('')};
}
};
badge();
const jsonP=fetch('products.json').then(r=>r.json());
async function loadData(){
const d=await jsonP;
if(!window.CC.configured)return d;
try{
const sb=await window.CC.client();if(!sb)return d;
let PC='id,vendor_id,name,description,price_xcd,category,image_url,image_label,featured,created_at,has_options';
const page=async from=>sb.from('products').select(PC).eq('active',true).order('created_at',{ascending:false}).order('id',{ascending:true}).range(from,from+999);
const vr=await sb.from('vendors').select('id,name,description,location,tier').order('name');let pr=await page(0);
// v1.20: a missing column grant gives 42501 "permission denied" (the message may not name the column): retry once without image_label
// v1.23: has_options comes with storefront_options.sql; before it runs (column missing or not granted) read without it
if(pr.error&&!/image_label/.test(pr.error.message||'')&&(/has_options/.test(pr.error.message||'')||pr.error.code==='42703'||pr.error.code==='42501'||/permission denied/i.test(pr.error.message||''))){PC=PC.replace(',has_options','');pr=await page(0)}
if(pr.error&&(/image_label/.test(pr.error.message||'')||pr.error.code==='42501'||/permission denied/i.test(pr.error.message||''))){PC=PC.replace(',image_label','');pr=await page(0)}
if(vr.error||pr.error)throw (vr.error||pr.error);
// Supabase returns at most 1000 rows per request: read further pages (up to 10,000 products)
for(let from=1000;pr.data.length===from&&from<10000;from+=1000){const nx=await page(from);if(nx.error)break;pr={data:pr.data.concat(nx.data)}}
const cc=Object.fromEntries(d.categories.map(c=>[c.id,c.color]));
const L=window.CC.TIER_LABEL;
d.vendors=vr.data.map(v=>({id:v.id,name:v.name,tier:L[v.tier]||'Lite',location:v.location||'',about:v.description||''}));
d.products=pr.data.map(p=>({id:p.id,vendorId:p.vendor_id,category:p.category,name:p.name,price:Number(p.price_xcd),currency:'XCD',description:p.description||'',featured:!!p.featured,color:cc[p.category]||'#0e7490',imageUrl:/^https?:\/\//i.test(p.image_url||'')?p.image_url:null,imageLabel:p.image_label==='real'?'real':'stock',hasOptions:!!p.has_options}));
d.live=true;
}catch(e){console.warn('Supabase unavailable:',e&&e.message||e);
 // v1.20: in live mode never pass the sample catalogue off as real shops. A permission error (or any read error once Supabase is set up) shows a visible error instead.
 d.live=true;d.loadError=String(e&&e.message||e||'unknown error');d.products=[];d.vendors=[]}
return d}
const loadErr=d=>{const m=document.querySelector('main');if(!m)return;const bx=document.createElement('div');bx.className='notice err loaderr';bx.setAttribute('role','alert');bx.innerHTML='<strong>Could not load products right now.</strong> The marketplace could not read the product list from the server ('+esc(d.loadError)+'). Please try again in a few minutes. Your cart is kept.';m.prepend(bx)};
loadData().then(async d=>{DATA=d;if(d.loadError)loadErr(d);else{if(C()){try{await C().sync(await window.CC.client(),d.products||[])}catch(e){pruneCart(d.products||[])}}else pruneCart(d.products||[])}pages[document.body.dataset.page]();document.querySelectorAll('.grid>.card,.cats>.cat').forEach(x=>x.classList.add('rv'));window.CC_REVEAL&&window.CC_REVEAL()}).catch(e=>{console.error(e);document.querySelector('main').innerHTML='<p>Could not load data.</p>'});
})();

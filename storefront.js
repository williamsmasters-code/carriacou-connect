// v1.22 Storefront templates (Phase 1): the public template shop page.
// CC.storefront.render(el, ctx, info, opts) draws a template shop: banner + logo, tagline, accent colour, open-now badge,
//   ready time, shop sections (menu sections, category tiles or aisles), "Other items", Add to cart, opening hours,
//   and a printable / shareable menu with a QR code. ctx is the same object custom layouts get (see custom/example/layout.js).
// info comes from the shop_storefront RPC. Everything shop-typed is escaped; photo links must be https (also checked in SQL).
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const TZ='America/Grenada';
const TEMPLATES={
 pizzeria:{label:'Pizzeria',style:'menu',blurb:'Menu sections (Pizzas, Sides, Drinks), open-now badge and ready time. The Pizza Builder comes in a later phase.'},
 restaurant:{label:'Restaurant / Food Services',style:'menu',blurb:'A menu page with sections, opening hours, ready time and a printable menu.'},
 auto_parts:{label:'Automotive Parts',style:'tiles',blurb:'Category tiles (Brakes, Filters, Oils) with a catalogue layout.'},
 building_supplies:{label:'Building Supplies',style:'tiles',blurb:'Category tiles (Cement, Lumber, Plumbing) with a catalogue layout.'},
 food_store:{label:'Food Store',style:'aisles',blurb:'Aisles (Produce, Dairy, Dry Goods) with a quick shopping layout.'}};
const DAYS=['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
const hm=t=>{const m=/^(\d{1,2}):(\d{2})/.exec(t||'');if(!m)return '';let h=+m[1];const ap=h>=12?'PM':'AM';h=h%12||12;return h+':'+m[2]+' '+ap};
const tOf=d=>new Date(d).toLocaleTimeString('en-US',{timeZone:TZ,hour:'numeric',minute:'2-digit'});
const dayKey=d=>new Date(d).toLocaleDateString('en-CA',{timeZone:TZ});
const dayName=d=>new Date(d).toLocaleDateString('en-US',{timeZone:TZ,weekday:'long'});
const when=d=>{const k=dayKey(d),t=dayKey(Date.now()),tm=dayKey(Date.now()+864e5);return (k===t?'today ':k===tm?'tomorrow ':dayName(d)+' ')+tOf(d)};
const accentOk=a=>/^#[0-9a-fA-F]{6}$/.test(a||'');
const urlOk=u=>/^https:\/\/[^\s<>"']+$/.test(u||'');
// badge text from shop_hours: {set, open_now, closes_at, next_open}
function badge(h){
 if(!h||!h.set)return null;
 if(h.open_now)return {open:true,text:'Open now'+(h.closes_at?' · closes '+tOf(h.closes_at):'')};
 if(!h.next_open)return {open:false,text:'Closed'};
 const k=dayKey(h.next_open),t=dayKey(Date.now());
 return {open:false,text:k===t?'Closed · opens '+tOf(h.next_open):'Closed today · opens '+when(h.next_open)};
}
function readyLine(info){
 const s=info.settings||{},h=info.hours||{},m=s.ready_minutes;
 if(h.set&&!h.open_now){
  if(!s.accept_orders_when_closed)return {closed:true,text:'Closed right now. Orders open again '+(h.next_open?when(h.next_open):'when the shop opens')+'.'};
  if(h.next_open)return {closed:false,text:'Closed now, but you can still order: ready around '+when(new Date(h.next_open).getTime()+(m||0)*6e4)+' once the shop opens.'};
 }
 if(!m)return null;
 return {closed:false,text:(s.busy?'Busy right now: ':'')+'Ready in about '+m+' min (around '+tOf(Date.now()+m*6e4)+')'};
}
function hoursHtml(h){
 if(!h||!h.set)return '';
 const by={};(h.hours||[]).forEach(r=>{(by[r.weekday]=by[r.weekday]||[]).push(hm(r.opens)+' – '+hm(r.closes))});
 const ex=(h.exceptions||[]).slice(0,6).map(e=>`<li><b>${esc(new Date(e.day+'T12:00:00').toLocaleDateString('en-US',{weekday:'short',day:'numeric',month:'short'}))}</b>: ${e.closed?'Closed':esc(hm(e.opens)+' – '+hm(e.closes))}${e.note?' <span class="muted">('+esc(e.note)+')</span>':''}</li>`).join('');
 return `<details class="sf-hours"><summary>Opening hours</summary><ul>${[1,2,3,4,5,6,0].map(d=>`<li><b>${DAYS[d].slice(0,3)}</b> ${by[d]?esc(by[d].join(', ')):'<span class="muted">Closed</span>'}</li>`).join('')}</ul>${ex?`<p class="muted">Special dates</p><ul>${ex}</ul>`:''}<p class="muted"><small>Carriacou time (AST).</small></p></details>`;
}
function groups(ctx,info){
 const secs=(info.sections||[]).slice().sort((a,b)=>a.position-b.position),map=info.product_sections||{};
 const g=secs.map(s=>({id:s.id,name:s.name,items:[]})),byId={};g.forEach(x=>byId[x.id]=x);
 const other={id:'other',name:secs.length?'Other items':'All items',items:[]};
 ctx.products.slice().sort((a,b)=>(b.featured-a.featured)||a.name.localeCompare(b.name)).forEach(p=>{const s=byId[map[p.id]];(s?s.items:other.items).push(p)});
 return g.filter(x=>x.items.length).concat(other.items.length?[other]:[]);
}
function render(el,ctx,info,opts){
 opts=opts||{};const H=ctx.helpers,s=info.settings||{},key=opts.template||info.template,T=TEMPLATES[key]||TEMPLATES.restaurant;
 const b=badge(info.hours),rl=readyLine(info),gs=groups(ctx,info),blocked=!!(rl&&rl.closed);
 const anchor=g=>'sf-sec-'+String(g.id).replace(/[^a-z0-9-]/gi,'');
 const item=p=>`<article class="sf-item"><div class="sf-txt"><h3><a href="${esc(H.productUrl(p.id))}">${esc(p.name)}</a>${p.featured?' <span class="sf-star">★</span>':''}</h3>${p.description?`<p>${esc(p.description)}</p>`:''}</div><div class="sf-buy"><b>${esc(H.xcd(p.price))}</b><button type="button" class="btn sf-add" data-add="${esc(p.id)}"${blocked?' disabled title="The shop is closed right now"':''}>${blocked?'Closed':'Add'}</button></div></article>`;
 const nav=gs.length>1?(T.style==='tiles'
   ?`<nav class="sf-tiles" aria-label="Categories">${gs.map(g=>`<a class="sf-tile" href="#${anchor(g)}"><b>${esc(g.name)}</b><small>${g.items.length} item${g.items.length===1?'':'s'}</small></a>`).join('')}</nav>`
   :`<nav class="sf-chips" aria-label="${T.style==='aisles'?'Aisles':'Menu sections'}">${gs.map(g=>`<a href="#${anchor(g)}">${esc(g.name)}</a>`).join('')}</nav>`):'';
 el.innerHTML=`<div class="sf sf-${esc(key)} sf-style-${T.style}"${accentOk(s.accent)?` style="--sf-accent:${s.accent}"`:''}>
  ${opts.previewNote?`<div class="notice sf-prevnote" role="status">${opts.previewNote}</div>`:''}
  <section class="sf-hero${urlOk(s.banner_url)?' has-banner':''}">${urlOk(s.banner_url)?`<img class="sf-banner" src="${esc(s.banner_url)}" alt="" loading="lazy" referrerpolicy="no-referrer">`:''}
   <div class="sf-id">${urlOk(s.logo_url)?`<img class="sf-logo" src="${esc(s.logo_url)}" alt="${esc(ctx.shop.name)} logo" referrerpolicy="no-referrer">`:`<span class="sf-logo sf-mono" aria-hidden="true">${esc((ctx.shop.name||'?').trim().charAt(0).toUpperCase())}</span>`}
    <div><span class="sf-kick">${esc(T.label)}</span><h1>${esc(ctx.shop.name)}</h1>${s.tagline?`<p class="sf-tag">${esc(s.tagline)}</p>`:''}
     <p class="sf-meta">${b?`<span class="sf-badge ${b.open?'open':'closed'}">${esc(b.text)}</span>`:''}${ctx.shop.location?`<span class="muted">📍 ${esc(ctx.shop.location)}</span>`:''}</p></div></div></section>
  ${rl?`<p class="sf-ready${rl.closed?' closed':''}" role="status">${esc(rl.text)}</p>`:''}
  ${nav}
  <div class="sf-tools"><button type="button" class="btn ghost sf-print">Print menu</button> <button type="button" class="btn ghost sf-share">Share</button></div>
  <div class="sf-sharebox" hidden></div>
  ${gs.length?gs.map(g=>`<section class="sf-sec" id="${anchor(g)}"><h2>${esc(g.name)}</h2><div class="sf-items">${g.items.map(item).join('')}</div></section>`).join(''):'<p class="muted">No items yet.</p>'}
  ${hoursHtml(info.hours)}
  <p class="sf-msg" role="status" hidden></p></div>`;
 const added=()=>{if(ctx.cart.refreshBadge)ctx.cart.refreshBadge();const n=ctx.cart.count()+(C.linesCount?C.linesCount():0),m=el.querySelector('.sf-msg');m.hidden=false;m.innerHTML='Added to your cart ('+n+' item'+(n===1?'':'s')+'). <a href="cart.html">View cart</a>'};
 let OPT={};   // v1.23: items with options (shop_option_products): Choose opens the configurator, a locked set item adds in one tap
 el.querySelectorAll('[data-add]').forEach(x=>x.onclick=async()=>{const id=x.dataset.add,o=OPT[id];
  if(o&&C.opts){if(o.preset_mode==='locked'&&!o.line_note_enabled){x.disabled=true;const p=ctx.products.find(q=>q.id===id)||{id};const r=await C.opts.addPreset(p,1);x.disabled=false;if(r.error){const m=el.querySelector('.sf-msg');m.hidden=false;m.textContent=r.error.message;return}added();return}
   C.opts.open({productId:id,onDone:added});return}
  ctx.cart.add(id,1);added()});
 if(C.opts&&!opts.previewNote&&!blocked&&ctx.sb!==null){(async()=>{try{const sb=ctx.sb||await C.client();OPT=await C.opts.shopInfo(sb,ctx.shop.id);
  Object.entries(OPT).forEach(([id,o])=>{const b=el.querySelector('[data-add="'+CSS.escape(id)+'"]');if(!b)return;const pe=b.parentNode.querySelector('b');
   if(!o.orderable){b.disabled=true;b.textContent='Unavailable';b.title='This item cannot be ordered right now';return}
   b.textContent=o.preset_mode==='locked'?'Add set':'Choose';b.classList.add('sf-choose');const pr=ctx.products.find(q=>q.id===id);if(pe&&o.preset_mode!=='locked')pe.textContent='from '+H.xcd(o.start_price_xcd!=null?o.start_price_xcd:(pr?pr.price:0));else if(pe&&o.start_price_xcd!=null)pe.textContent=H.xcd(o.start_price_xcd)})}catch(e){}})()}
 el.querySelectorAll('img.sf-banner,img.sf-logo').forEach(i=>i.onerror=()=>{if(i.classList.contains('sf-banner'))i.closest('.sf-hero').classList.remove('has-banner');i.remove()});   // broken photo link: just hide it
 el.querySelector('.sf-print').onclick=()=>printMenu(ctx,info,gs,key);
 el.querySelector('.sf-share').onclick=()=>share(el.querySelector('.sf-sharebox'),ctx);
}
const shopUrl=ctx=>{const u=new URL('vendor.html',location.href);u.searchParams.set('id',ctx.shop.id);return u.href};
let qrP=null;
const loadQr=()=>{if(window.qrcode)return Promise.resolve();if(qrP)return qrP;qrP=new Promise((res,rej)=>{const s=document.createElement('script');s.src='vendor/qrcode.js';s.onload=()=>res();s.onerror=()=>{qrP=null;rej(new Error('QR library missing'))};document.head.appendChild(s)});return qrP};
async function qrSvg(text,px){
 try{await loadQr();const q=window.qrcode(0,'M');q.addData(text);q.make();const n=q.getModuleCount(),m=4;let d='';
  for(let r=0;r<n;r++)for(let c=0;c<n;c++)if(q.isDark(r,c))d+='M'+(c+m)+' '+(r+m)+'h1v1h-1z';
  return '<svg class="qr" role="img" aria-label="QR code for the shop page" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 '+(n+2*m)+' '+(n+2*m)+'" width="'+px+'" height="'+px+'" shape-rendering="crispEdges"><rect width="100%" height="100%" fill="#fff"/><path d="'+d+'" fill="#04202c"/></svg>'}
 catch(e){return ''}}
async function share(box,ctx){
 if(!box.hidden){box.hidden=true;return}
 const u=shopUrl(ctx);box.hidden=false;box.innerHTML=`<div class="sf-qr">${await qrSvg(u,150)}</div><p>Scan to open this shop, or copy the link:</p><p><input class="sf-link" readonly value="${esc(u)}" aria-label="Shop link"> <button type="button" class="btn alt sf-copy">Copy link</button></p>`;
 box.querySelector('.sf-copy').onclick=async()=>{const i=box.querySelector('.sf-link');i.select();try{await navigator.clipboard.writeText(u);box.querySelector('.sf-copy').textContent='Copied'}catch(e){document.execCommand&&document.execCommand('copy')}};
}
async function printMenu(ctx,info,gs,key){
 const H=ctx.helpers,s=info.settings||{},T=TEMPLATES[key]||TEMPLATES.restaurant,u=shopUrl(ctx);
 let pv=document.getElementById('sf-printview');if(pv)pv.remove();
 pv=document.createElement('div');pv.id='sf-printview';pv.className='sf-printview';
 pv.innerHTML=`<div class="sfp-head"><div><h1>${esc(ctx.shop.name)}</h1>${s.tagline?`<p>${esc(s.tagline)}</p>`:''}<p class="sfp-sub">${esc(T.label)} · ${esc(ctx.shop.location||'Carriacou')} · Prices in EC$</p></div><div class="sfp-qr">${await qrSvg(u,110)}<small>Order online</small></div></div>
  ${gs.map(g=>`<section><h2>${esc(g.name)}</h2><table>${g.items.map(p=>`<tr><td><b>${esc(p.name)}</b>${p.description?`<br><small>${esc(p.description)}</small>`:''}</td><td class="sfp-p">${esc(H.xcd(p.price))}</td></tr>`).join('')}</table></section>`).join('')}
  ${info.hours&&info.hours.set?`<section><h2>Opening hours</h2><p>${(()=>{const by={};(info.hours.hours||[]).forEach(r=>{(by[r.weekday]=by[r.weekday]||[]).push(hm(r.opens)+'–'+hm(r.closes))});return [1,2,3,4,5,6,0].map(d=>DAYS[d].slice(0,3)+' '+(by[d]?by[d].join(', '):'Closed')).map(esc).join(' · ')})()}</p></section>`:''}
  <p class="sfp-foot">${esc(u)} · Printed ${esc(new Date().toLocaleDateString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric'}))}. Prices can change; the shop page always has the latest.</p>
  <p class="sfp-acts"><button type="button" class="btn" data-sfp-print>Print</button> <button type="button" class="btn ghost" data-sfp-close>Close</button></p>`;
 document.body.appendChild(pv);document.body.classList.add('sf-printing');
 const close=()=>{pv.remove();document.body.classList.remove('sf-printing')};
 pv.querySelector('[data-sfp-close]').onclick=close;pv.querySelector('[data-sfp-print]').onclick=()=>window.print();
 pv.querySelector('[data-sfp-print]').focus();
 return pv;
}
async function load(sb,vendorId,preview){const r=await sb.rpc('shop_storefront',{p_vendor:vendorId,p_preview:!!preview});if(r.error)throw new Error(r.error.message);return r.data}
C.storefront={render,load,badge,readyLine,TEMPLATES,hm,when,tOf,printMenu};
})();

// v1.24 Kitchen view (Storefront templates, Phase 3): one big, easy-to-read ticket per open order (New and Confirmed), with each item's
// size, crust and toppings split into Whole / Left half / Right half, the customer's notes and the ready time. Orders that came in while
// the shop was closed sit in a "Waiting for opening" group at the top. View and print only: order status is still changed on the order cards.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const tm=d=>d?new Date(d).toLocaleString('en-US',{timeZone:'America/Grenada',weekday:'short',hour:'numeric',minute:'2-digit'})+' AST':'';
const OPEN=['placed','confirmed'];
// v1.27 Restaurant: catering orders (scheduled for a date) get their own group, soonest first
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:'America/Grenada',weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})+' AST':'';
// split one order line's saved choices into the plain list and the pizza halves
function split(it){const sel=C.pzSortSel&&Array.isArray(it.selections)?C.pzSortSel(it.selections):(Array.isArray(it.selections)?it.selections:[]);const top=[],W=[],L=[],R=[];
 sel.forEach(s=>{const n=s.option||s.name||'';if(!n)return;
  if(s.placement==='left')L.push(n);else if(s.placement==='right')R.push(n);
  else if(sel.some(x=>x.group_id===s.group_id&&(x.placement==='left'||x.placement==='right')))W.push(n);
  else top.push((s.group?s.group+': ':'')+n)});
 return {top,W,L,R,has:L.length||R.length}}
function itemHtml(it){const x=split(it);const plain=!Array.isArray(it.selections)&&it.options_summary;
 return `<li class="kt-it"><div class="kt-q">${it.quantity}×</div><div><b>${esc(it.product_name)}</b>
  ${x.top.length?`<ul class="kt-opts">${x.top.map(t=>`<li>${esc(t)}</li>`).join('')}</ul>`:plain?`<div class="kt-opts">${esc(C.pzSortSummary?C.pzSortSummary(it.options_summary):it.options_summary)}</div>`:''}
  ${x.has?`<div class="kt-halves">${x.W.length?`<div><span>Whole</span>${x.W.map(esc).join(', ')}</div>`:''}<div class="kt-l"><span>Left half</span>${x.L.map(esc).join(', ')||'—'}</div><div class="kt-r"><span>Right half</span>${x.R.map(esc).join(', ')||'—'}</div></div>`:''}
  ${it.line_note?`<div class="kt-note">Note: ${esc(it.line_note)}</div>`:''}</div></li>`}
function ticket(o){const st=(C.SLABEL&&C.SLABEL[o.status])||o.status;
 return `<article class="kt-t${o.status==='placed'?' new':''}"><div class="kt-th"><b>${esc(o.order_number)}</b><span class="kt-st">${esc(st)}</span></div>
  ${o.is_catering?`<p class="kt-cat"><b>CATERING</b> for ${esc(dt(o.scheduled_for))}</p>`:''}
  <p class="kt-meta">${esc(o.contact_name||'')}${o.fulfilment==='delivery'?' · Delivery':o.fulfilment==='dine_in'?' · <b>'+esc(o.table_name||'Dine-in')+'</b>'+(o.round_no?' (round '+o.round_no+')':''):' · Pickup'} · ordered ${esc(tm(o.created_at))}${o.menu_name&&!o.is_catering?' · '+esc(o.menu_name)+' menu':''}${o.ready_estimate_at&&!o.is_catering?`<br><b>Ready around ${esc(tm(o.ready_estimate_at))}</b>`:''}</p>
  ${o.discount_source==='deal'&&o.discount_label?`<p class="kt-deal">Deal: ${esc(o.discount_label)}</p>`:''}
  <ul class="kt-items">${(o.order_items||[]).map(itemHtml).join('')}</ul>
  ${o.notes?`<div class="kt-note">Order note: ${esc(o.notes)}</div>`:''}</article>`}
function html(orders){const open=(orders||[]).filter(o=>OPEN.includes(o.status)).sort((a,b)=>new Date(a.created_at)-new Date(b.created_at));
 const cat=open.filter(o=>o.is_catering).sort((a,b)=>new Date(a.scheduled_for)-new Date(b.scheduled_for));
 const wait=open.filter(o=>o.placed_while_closed&&o.status==='placed'&&!o.is_catering),now=open.filter(o=>!wait.includes(o)&&!cat.includes(o));
 return {open,body:`${cat.length?`<h3 class="kt-h">Catering orders (${cat.length})</h3><p class="muted">Scheduled for a date: soonest first.</p><div class="kt-grid">${cat.map(ticket).join('')}</div>`:''}${wait.length?`<h3 class="kt-h">Waiting for opening (${wait.length})</h3><p class="muted">Placed while the shop was closed. Start these when you open.</p><div class="kt-grid">${wait.map(ticket).join('')}</div>`:''}
  <h3 class="kt-h">To make (${now.length})</h3>${now.length?`<div class="kt-grid">${now.map(ticket).join('')}</div>`:'<p class="muted">No open orders right now.</p>'}`}}
// v1.35 Kitchen tickets print in English whatever language the screen shows: the tickets are written into a separate
// hidden page (the translator never touches it) and that page is printed. Name, notes and items are shown as entered.
function printEnglish(body){const f=document.createElement('iframe');f.setAttribute('aria-hidden','true');f.setAttribute('tabindex','-1');f.style.cssText='position:fixed;right:0;bottom:0;width:0;height:0;border:0;visibility:hidden';
 let done=false;const go=()=>{if(done)return;done=true;try{f.contentWindow.focus();f.contentWindow.print()}catch(e){window.print()}setTimeout(()=>f.remove(),1500)};
 f.onload=()=>setTimeout(go,150);document.body.appendChild(f);
 const w=f.contentWindow.document;w.open();w.write('<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Kitchen tickets</title><link rel="stylesheet" href="style.css"></head><body class="kt-printing"><div id="kt-dlg" class="kt-wrap"><div class="kt-body">'+body+'</div></div></body></html>');w.close();setTimeout(go,1500)}
function open(orders,o={}){let d=document.getElementById('kt-dlg');if(d)d.remove();let last='';
 d=document.createElement('div');d.id='kt-dlg';d.className='kt-wrap';d.setAttribute('role','dialog');d.setAttribute('aria-modal','true');d.setAttribute('aria-label','Kitchen view');
 const paint=list=>{const h=html(list);d.innerHTML=`<div class="kt-bar"><h2>Kitchen view</h2><span class="muted">${h.open.length} open order${h.open.length===1?'':'s'} · oldest first</span><span class="kt-sp"></span><button type="button" class="btn ghost" id="kt-print">Print</button><button type="button" class="btn" id="kt-close">Close</button></div><div class="kt-body">${h.body}</div>`;
  last=h.body;d.querySelector('#kt-close').onclick=close;d.querySelector('#kt-print').onclick=()=>printEnglish(last)};
 const close=()=>{d.remove();document.removeEventListener('keydown',key);if(o.onClose)o.onClose()};
 const key=e=>{if(e.key==='Escape')close()};
 paint(orders);document.body.appendChild(d);document.addEventListener('keydown',key);d.querySelector('#kt-close').focus();
 return {update:paint,close}}
C.kitchen={open,split,itemHtml,ticket,waiting:orders=>(orders||[]).filter(o=>o.placed_while_closed&&o.status==='placed').length};
})();

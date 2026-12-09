// v1.33 Order Board Phase 2: tables and dine-in tabs (Pizzeria_Order_Board_Plan.txt, Phase 2).
// The board gets a Tables view: a grid of the shop's tables (free / seated / cooking / food ready / served, running total and how
// many items are still to serve). Tap a table to open a tab (party name optional), add rounds from the normal menu (the item
// configurator and Pizza Builder write into this tab's own round list through CC.opts.open({sink})), tick items Served with a
// big button (undo for 2 minutes), record a part payment, and close the tab with cash or card at the counter. Each round is a
// kitchen ticket on the board (lands in Preparing). Every price is worked out on the server; this file never sends a price.
// Server side: supabase/tables_tabs_v1_33.sql (vendor_tables_board, vendor_tables_save, vendor_tab_*).
(function(){
const C=window.CC;if(!C)return;
const esc=C.esc,$=s=>document.querySelector(s),main=()=>document.querySelector('main');
const TZ='America/Grenada';
const tm=d=>d?new Date(d).toLocaleTimeString('en-US',{timeZone:TZ,hour:'numeric',minute:'2-digit'}):'';
const xcd=n=>'EC$'+(Number(n)||0).toFixed(2);
const mins=d=>Math.max(0,Math.round((Date.now()-new Date(d))/60000));
const dur=d=>{const m=mins(d);return m<60?m+' min':Math.floor(m/60)+' h '+(m%60)+' min'};
const LS={get(k,d){try{const v=localStorage.getItem(k);return v==null?d:JSON.parse(v)}catch(e){return d}},set(k,v){try{if(v==null)localStorage.removeItem(k);else localStorage.setItem(k,JSON.stringify(v))}catch(e){}}};
const missing=m=>/Could not find the function|schema cache|PGRST202|does not exist/i.test(m||'');
const transient=e=>!navigator.onLine||/fetch|network|timeout|load failed|offline|503|502|504|ECONN/i.test((e&&(e.message||e))||'');
const narrow=()=>window.matchMedia('(max-width:759px)').matches;
const STATE={free:'Free',seated:'Seated',cooking:'Cooking',ready:'Food ready',served:'Served',closed:'Closed'};
const PAY={cash:'Cash',card:'Card at the counter',mixed:'Cash and card',none:'Nothing to pay',bank:'Bank',other:'Other'};
const ST={placed:'New',confirmed:'Preparing',ready:'Ready',completed:'Done',cancelled:'Cancelled'};
const T={S:null,ok:false,why:'',grid:null,sel:null,tab:null,err:'',busy:false,loadingTab:false,products:null,opt:{},cat:'',q:'',sending:false};

// ---------- data ----------
async function init(S){T.S=S;
 try{const r=await S.sb.rpc('vendor_tables_board',{p_vendor:S.vid});
  if(r.error){T.ok=false;T.why=missing(r.error.message)?'sql':(r.error.message||'');return}
  T.grid=r.data;T.ok=true}catch(e){T.ok=false;T.why=transient(e)?'net':''}}
async function load(){if(!T.ok||!T.S)return;
 const r=await T.S.sb.rpc('vendor_tables_board',{p_vendor:T.S.vid});if(r.error)throw r.error;T.grid=r.data;
 if(T.sel&&T.sel.tab)await loadTab(T.sel.tab,true)}
async function loadTab(id,quiet){
 const r=await T.S.sb.rpc('vendor_tab_get',{p_tab:id});
 if(r.error){if(!quiet)toast(r.error.message,true);return null}
 T.tab=r.data;return r.data}
const tables=()=>((T.grid&&T.grid.tables)||[]);
const tableOf=id=>tables().find(t=>t.id===id);
const openCount=()=>tables().filter(t=>t.tab).length;
const canUpd=()=>!!(T.grid&&T.grid.can_update);
const repaint=()=>{if(C.board&&C.board.paint)C.board.paint()};
async function rpc(fn,args){let r;try{r=await T.S.sb.rpc(fn,args)}catch(e){r={error:{message:(e&&e.message)||'Network error'}}}return r}

// ---------- the round being built (a line store for CC.opts.open / CC.pizza.open) ----------
const Cart={tab:null,lines:[],key:null,note:'',
 k(){return 'cc_tab_round_'+this.tab},
 use(tab){if(this.tab===tab)return;this.tab=tab;const v=LS.get(this.k(),null)||{};this.lines=v.lines||[];this.key=v.key||null;this.note=v.note||''},
 save(){LS.set(this.k(),this.lines.length||this.note?{lines:this.lines,key:this.key,note:this.note}:null)},
 clear(){this.lines=[];this.key=null;this.note='';this.save()},
 count(){return this.lines.reduce((n,l)=>n+l.qty,0)},
 est(){return this.lines.reduce((n,l)=>n+(Number(l.unit)||0)*l.qty,0)},
 addLine(l){const plain=!l.selections&&!l.note;const same=plain&&this.lines.find(x=>x.product_id===l.product_id&&!x.selections&&!x.note);
  if(same)same.qty=Math.min(99,same.qty+(l.qty||1));
  else this.lines.push({lid:C.uuid(),product_id:l.product_id,qty:Math.max(1,Math.min(99,l.qty||1)),selections:l.selections||null,note:l.note||'',summary:l.summary||'',unit:l.unit,regular:l.regular,name:l.name||'Item'});
  this.key=null;this.save();drawMenu();return {data:true}},
 updateLine(lid,qty,s,note,meta){const l=this.lines.find(x=>x.lid===lid);if(!l)return {error:{message:'That line is gone'}};
  l.qty=Math.max(1,Math.min(99,qty||1));l.selections=s||null;l.note=note||'';if(meta){l.summary=meta.summary;l.unit=meta.unit;l.regular=meta.regular}
  this.key=null;this.save();drawMenu();return {data:true}}};

// ---------- painting ----------
function card(t){const tb=t.tab,s=(tb&&tb.totals)||{},on=T.sel&&T.sel.table===t.id;
 return `<button type="button" class="tb-card st-${esc(t.state)}${on?' on':''}" data-tb="pick" data-id="${esc(t.id)}" aria-pressed="${on}">
  <span class="tb-cn">${esc(t.name)}</span>${t.seats?`<span class="tb-seats">${t.seats} seats</span>`:''}
  <span class="tb-st" data-i18n-ctx="tbl">${esc(STATE[t.state]||t.state)}</span>
  ${tb?`<span class="tb-party">${esc(tb.party_name||'Guest')}${tb.covers?' · '+tb.covers:''}</span>
   <span class="tb-tot">${xcd(s.total_xcd)}</span>
   <span class="tb-meta">${s.unserved?`<b class="tb-un">${s.unserved} to serve</b>`:(s.rounds?'All served':'No order yet')} · ${esc(dur(tb.opened_at))}</span>`:'<span class="tb-meta">Tap to seat</span>'}</button>`}
function html(){
 if(!T.ok)return `<div class="notice">${T.why==='sql'?'Tables need the v1.33 database update (supabase/tables_tabs_v1_33.sql).':esc(T.why||'Tables could not be loaded.')}</div>`;
 const g=T.grid||{},ts=tables(),showPanel=!!T.sel;
 const grid=`<section class="tb-gridw" aria-label="Tables"><div class="tb-head"><h2>Tables <span class="bd-cnt">${openCount()} open</span></h2>
   ${g.can_manage?'<button type="button" class="btn ghost bd-sm" data-tb="setup">Tables setup</button>':''}</div>
   ${ts.length?`<div class="tb-grid">${ts.map(card).join('')}</div>`:`<div class="tb-empty"><p>No tables yet.</p>${g.can_manage?'<p><button type="button" class="btn" data-tb="setup">Set up your tables</button></p>':'<p class="muted">Ask the owner or a sub-admin to set up tables.</p>'}</div>`}
   ${(g.closed_today||[]).length?`<details class="tb-closed"><summary>Closed tabs today (${g.closed_today.length})</summary><ul>${g.closed_today.map(x=>`<li><button type="button" class="linkbtn" data-tb="receipt" data-id="${esc(x.id)}">${esc(x.table_name)} · ${esc(x.party_name||'Guest')} · ${xcd(x.total_xcd)} · ${esc(PAY[x.close_method]||x.close_method||'')} · ${esc(tm(x.closed_at))} AST</button></li>`).join('')}</ul></details>`:''}</section>`;
 return `<div class="tb-wrap${showPanel?' show-tab':''}">${grid}<section class="tb-panel" aria-live="polite">${narrow()&&showPanel?'<button type="button" class="btn ghost bd-sm bd-back" data-tb="back">← All tables</button>':''}${panel()}</section></div>`}
function panel(){
 if(!T.sel)return `<div class="bd-none"><p>${tables().length?'Pick a table to seat guests, add a round or close the bill.':'Tables you set up show here.'}</p></div>`;
 const t=tableOf(T.sel.table);
 if(T.sel.tab){const x=T.tab&&T.tab.id===T.sel.tab?T.tab:null;if(!x)return '<p class="muted">Loading the tab…</p>';return x.status==='closed'?receipt(x):tabView(x)}
 if(!t)return '<p class="muted">That table is no longer listed.</p>';
 if(!canUpd())return `<div class="bd-none"><p>${esc(t.name)} is free. You can view tables; ask the owner for order permissions to seat guests.</p></div>`;
 return `<form class="tb-open" data-tbform="open"><h2>${esc(t.name)} is free</h2>
  <label>Name for the tab (optional)<input id="tb-party" maxlength="60" placeholder="e.g. Smith, or leave blank for Guest" autocomplete="off"></label>
  <label>Guests (optional)<input id="tb-covers" type="number" min="1" max="99" inputmode="numeric" placeholder="${t.seats||''}"></label>
  <button class="btn bd-big" type="submit">Open tab on ${esc(t.name)}</button></form>`}
function itemRow(i,r,live){const left=i.quantity-i.delivered_qty,done=left<=0,can=live&&canUpd()&&r.status!=='cancelled';
 return `<li class="tb-it${done?' done':''}"><div class="tb-itx"><span class="tb-q">${i.quantity}×</span><span class="tb-nm">${esc(i.product_name)}${C.optLine?C.optLine(i):''}</span></div>
  <div class="tb-itr"><span class="tb-sv" aria-label="Served ${i.delivered_qty} of ${i.quantity}">${done?'✓ Served':i.delivered_qty?i.delivered_qty+' of '+i.quantity+' served':'Not served'}</span>
  ${can&&!done?`<button type="button" class="btn tb-serve" data-tb="serve" data-id="${esc(i.id)}">Served${i.quantity>1&&left>1?' all '+left:''}</button>${left>1?`<button type="button" class="btn ghost tb-one" data-tb="serve1" data-id="${esc(i.id)}" aria-label="Serve one ${esc(i.product_name)}">+1</button>`:''}`:''}
  ${can&&i.undo?`<button type="button" class="btn ghost bd-sm" data-tb="undo" data-id="${esc(i.undo.serve_id)}">Undo</button>`:''}</div></li>`}
function totalsHtml(s,final){return `<dl class="tb-tots"><div><dt>Subtotal</dt><dd>${xcd(s.subtotal_xcd)}</dd></div>
  ${Number(s.discount_xcd)>0?`<div><dt>Discounts</dt><dd>− ${xcd(s.discount_xcd)}</dd></div>`:''}
  <div class="tb-total"><dt>Total</dt><dd>${xcd(s.total_xcd)}</dd></div>
  ${Number(s.savings_xcd)>0?`<div class="tb-saved"><dt>You saved</dt><dd>${xcd(s.savings_xcd)}</dd></div>`:''}
  ${Number(s.paid_xcd)>0||final?`<div><dt>Paid</dt><dd>${xcd(s.paid_xcd)}</dd></div>`:''}
  <div class="tb-bal"><dt>Balance due</dt><dd>${xcd(s.balance_xcd)}</dd></div></dl>`}
function tabView(x){const s=x.totals||{},live=x.status==='open',kitchen=(s.tickets_new||0)+(s.tickets_prep||0);Cart.use(x.id);
 const rounds=(x.rounds||[]).map(r=>{const left=(r.items||[]).reduce((n,i)=>n+i.quantity-i.delivered_qty,0);
  return `<section class="tb-round tbr-${esc(r.status)}"><div class="tb-rh"><h3>Round ${r.round_no} <small>${esc(r.order_number||'')} · ${esc(tm(r.created_at))} AST${r.placed_by_name?' · '+esc(r.placed_by_name):''}</small></h3>
   <span class="st st-${esc(r.status)}">${esc(ST[r.status]||r.status)}</span>${r.status==='confirmed'&&r.ready_estimate_at?`<small class="muted">ready ~${esc(tm(r.ready_estimate_at))}</small>`:''}</div>
   ${r.notes?`<p class="kt-note">Note: ${esc(r.notes)}</p>`:''}
   <ul class="tb-items">${(r.items||[]).map(i=>itemRow(i,r,live)).join('')}</ul>
   ${live&&canUpd()&&r.status!=='cancelled'?`<div class="tb-ract">${left>0?`<button type="button" class="btn ghost" data-tb="serveall" data-id="${esc(r.id)}">Serve whole round</button>`:''}${r.status==='confirmed'?`<button type="button" class="btn ghost" data-tb="ready" data-id="${esc(r.id)}">Mark ready</button>`:''}</div>`:''}</section>`}).join('');
 return `<article class="tb-tab"><div class="tb-th"><div><div class="bd-num">${esc(x.tab_number)}</div><h2 class="bd-name">${esc(x.table_name)} · ${esc(x.party_name||'Guest')}${x.covers?` <small>(${x.covers})</small>`:''}</h2>
  <p class="bd-meta">Open ${esc(dur(x.opened_at))} · since ${esc(tm(x.opened_at))} AST${x.opened_by_name?' · '+esc(x.opened_by_name):''} ${live&&canUpd()?'<button type="button" class="linkbtn" data-tb="rename">Edit name</button>':''}</p></div>
  <span class="tb-st big st-${esc(x.state)}" data-i18n-ctx="tbl">${esc(STATE[x.state]||x.state)}</span></div>
  ${live&&canUpd()?`<div class="tb-acts"><button type="button" class="btn bd-big" data-tb="menu">+ Add items${Cart.count()?' ('+Cart.count()+' waiting)':''}</button>
   <button type="button" class="btn alt" data-tb="close"${x.can_close?'':' aria-disabled="true"'}>Close &amp; pay</button>
   ${Number(s.balance_xcd)>0?'<button type="button" class="btn ghost" data-tb="pay">Part payment</button>':''}
   <button type="button" class="btn ghost" data-tb="pdf">Bill (PDF)</button></div>
   ${kitchen?`<p class="muted tb-hint">${kitchen} round${kitchen===1?' is':'s are'} still in the kitchen. You can close the tab when every round is Ready.</p>`:''}`:''}
  ${s.unserved?`<p class="tb-unl"><b>${s.unserved}</b> item${s.unserved===1?'':'s'} still to serve</p>`:''}
  ${rounds||'<p class="muted">Nothing ordered yet. Tap “Add items” to send the first round to the kitchen.</p>'}
  ${totalsHtml(s,false)}<p class="notice" id="tb-msg" hidden></p></article>`}
function receipt(x){const s=x.totals||{};
 return `<article class="tb-rcpt"><div class="tb-rch" data-i18n-skip><h2>Receipt · ${esc(x.table_name)}</h2><p class="bd-meta">${esc(x.vendor_name||'')}${x.vendor_number?' · '+esc(x.vendor_number):''}<br>${esc(x.tab_number)} · ${esc(x.party_name||'Guest')}${x.covers?' · '+x.covers+' guests':''}<br>Closed ${esc(tm(x.closed_at))} AST${x.closed_by_name?' by '+esc(x.closed_by_name):''}</p></div>
  <table class="tb-rt" data-i18n-skip><tbody>${(x.rounds||[]).filter(r=>r.status!=='cancelled').map(r=>`<tr class="tb-rr"><th colspan="3">Round ${r.round_no} · ${esc(r.order_number)}</th></tr>${(r.items||[]).map(i=>`<tr><td class="q">${i.quantity}×</td><td>${esc(i.product_name)}${i.options_summary?`<small>${esc(C.pzSortSummary?C.pzSortSummary(i.options_summary):i.options_summary)}</small>`:''}</td><td class="a">${xcd(i.line_total_xcd)}</td></tr>`).join('')}${Number(r.discount_xcd)>0?`<tr><td></td><td>${esc(r.discount_label||'Discount')}</td><td class="a">− ${xcd(r.discount_xcd)}</td></tr>`:''}`).join('')}</tbody></table>
  <div data-i18n-skip>${totalsHtml(s,true)}</div>
  <p class="tb-paid" data-i18n-skip>Paid with <b>${esc(PAY[x.close_method]||x.close_method||'-')}</b>${x.close_note?' · '+esc(x.close_note):''}</p>
  <div class="bd-btns"><button type="button" class="btn" data-tb="pdf">Download receipt (PDF)</button>${narrow()?'':'<button type="button" class="btn ghost" data-tb="back">Back to tables</button>'}</div>
  <p class="muted"><small>The shop recorded this payment (cash or card at the counter). Carriacou Connect did not take it.</small></p><p class="notice" id="tb-msg" hidden></p></article>`}

// ---------- toast with undo ----------
let tT=null;
function toast(msg,bad,undo){let t=$('#tb-toast');if(!t){t=document.createElement('div');t.id='tb-toast';t.setAttribute('role','status');document.body.appendChild(t)}
 t.className='bd-toast tb-toast'+(bad?' bad':'');t.innerHTML=esc(msg)+(undo?' <button type="button" class="btn ghost bd-sm" id="tb-toast-undo">Undo</button>':'');t.hidden=false;
 if(undo)t.querySelector('#tb-toast-undo').onclick=async()=>{t.hidden=true;await doUndo(undo)};
 clearTimeout(tT);tT=setTimeout(()=>{t.hidden=true},undo?10000:(bad?7000:3500))}
async function doUndo(u){const r=await rpc('vendor_tab_serve_undo',u.batch?{p_serve:null,p_batch:u.batch}:{p_serve:u.serve,p_batch:null});
 if(r.error)toast(r.error.message,true);else toast('Undone');await after()}
async function after(){if(T.sel&&T.sel.tab)await loadTab(T.sel.tab,true);
 try{if(C.board&&C.board.refresh)await C.board.refresh();else await load()}catch(e){}repaint()} // board refresh also reloads tables, so new rounds show on the Orders view at once

// ---------- menu sheet (add a round) ----------
async function products(){if(T.products)return T.products;
 const r=await T.S.sb.from('products').select('id,name,price_xcd,category,stock_qty,active').eq('vendor_id',T.S.vid).eq('active',true).order('category',{ascending:true}).order('name',{ascending:true}).limit(1000);
 if(r.error)throw r.error;T.products=r.data||[];
 if(C.opts&&C.opts.shopInfo){try{T.opt=await C.opts.shopInfo(T.S.sb,T.S.vid)||{}}catch(e){T.opt={}}}
 return T.products}
function openMenu(){const x=T.tab;if(!x)return;Cart.use(x.id);
 let d=$('#tb-menu');if(d)d.remove();d=document.createElement('div');d.className='bd-dlgw tb-menuw';d.id='tb-menu';
 d.innerHTML=`<div class="tb-menu" role="dialog" aria-modal="true" aria-labelledby="tb-mh"><div class="tb-mtop"><h2 id="tb-mh">Add items · ${esc(x.table_name)}</h2><button type="button" class="optx" data-m="x" aria-label="Close">✕</button></div><div class="tb-mbody"><p class="muted">Loading the menu…</p></div></div>`;
 document.body.appendChild(d);d.addEventListener('keydown',e=>{if(e.key==='Escape'&&!document.getElementById('opt-dlg'))closeMenu()});
 d.addEventListener('click',menuClick);d.addEventListener('input',e=>{if(e.target.id==='tb-mq'){T.q=e.target.value;drawMenu(true)}if(e.target.id==='tb-rnote'){Cart.note=e.target.value.slice(0,500);Cart.key=null;Cart.save()}});
 products().then(()=>drawMenu()).catch(e=>{d.querySelector('.tb-mbody').innerHTML=`<div class="notice err">${esc(e.message||'Could not load the menu')}</div>`})}
function closeMenu(){const d=$('#tb-menu');if(d)d.remove();repaint()}
function drawMenu(keepFocus){const d=$('#tb-menu');if(!d||!T.products)return;
 const cats=[...new Set(T.products.map(p=>p.category||'Other'))];const q=T.q.trim().toLowerCase();
 const list=T.products.filter(p=>(!T.cat||(p.category||'Other')===T.cat)&&(!q||p.name.toLowerCase().includes(q)));
 const o=id=>T.opt[id];
 const prow=p=>{const x=o(p.id),out=p.stock_qty!=null&&p.stock_qty<=0;const from=x&&x.start_price_xcd!=null?Number(x.start_price_xcd):Number(p.price_xcd);
  return `<li><button type="button" class="tb-mi" data-m="add" data-id="${esc(p.id)}"${out?' disabled':''}><span class="tb-mn">${esc(p.name)}</span><span class="tb-mp">${x&&x.preset_mode!=='locked'?'from ':''}${xcd(from)}${x&&Number(x.save_xcd)>0?` <small class="tb-sv1">save ${xcd(x.save_xcd)}</small>`:''}${out?' · sold out':''}</span>${x&&x.preset_mode!=='locked'?'<span class="tb-mc">Choose…</span>':''}</button></li>`};
 const lines=Cart.lines.map(l=>`<li class="tb-cl"><div><b>${l.qty}× ${esc(l.name)}</b>${l.summary?`<small>${esc(C.pzSortSummary?C.pzSortSummary(l.summary):l.summary)}</small>`:''}${l.note?`<small>Note: ${esc(l.note)}</small>`:''}</div>
  <div class="tb-clr"><span>${l.unit!=null?xcd(Number(l.unit)*l.qty):''}</span><div class="ci-qty" role="group" aria-label="Quantity"><button type="button" data-m="dec" data-id="${esc(l.lid)}" aria-label="One less">−</button><span>${l.qty}</span><button type="button" data-m="inc" data-id="${esc(l.lid)}" aria-label="One more">+</button></div>
  ${l.selections?`<button type="button" class="linkbtn" data-m="edit" data-id="${esc(l.lid)}">Change</button>`:''}<button type="button" class="linkbtn" data-m="rm" data-id="${esc(l.lid)}">Remove</button></div></li>`).join('');
 const focusQ=keepFocus&&document.activeElement&&document.activeElement.id==='tb-mq';
 d.querySelector('.tb-mbody').innerHTML=`<div class="tb-mcols"><div class="tb-mlist"><input id="tb-mq" type="search" placeholder="Search the menu" value="${esc(T.q)}" aria-label="Search the menu">
   <div class="bd-chips tb-cats">${['',...cats].map(c=>`<button type="button" class="bd-chip${T.cat===c?' on':''}" data-m="cat" data-c="${esc(c)}">${esc(c||'All')}</button>`).join('')}</div>
   <ul class="tb-mitems">${list.map(prow).join('')||'<li class="muted">Nothing matches.</li>'}</ul></div>
  <aside class="tb-mcart" aria-label="This round"><h3>This round <span class="bd-cnt">${Cart.count()}</span></h3>
   ${Cart.lines.length?`<ul class="tb-clines">${lines}</ul>`:'<p class="muted">Tap items on the menu to add them.</p>'}
   <label>Note for the kitchen (optional)<input id="tb-rnote" maxlength="500" value="${esc(Cart.note)}" placeholder="e.g. bring drinks first"></label>
   <p class="muted"><small>About ${xcd(Cart.est())}. The shop's system works out the final price (deals and VAT included).</small></p>
   <button type="button" class="btn bd-big" data-m="send"${!Cart.lines.length||T.sending?' disabled':''}>${T.sending?'Sending…':'Send to kitchen'}</button><p class="notice err" id="tb-merr" hidden></p></aside></div>`;
 if(focusQ){const i=$('#tb-mq');i.focus();i.setSelectionRange(i.value.length,i.value.length)}}
async function menuClick(e){const b=e.target.closest('[data-m]');if(!b)return;const m=b.dataset.m,id=b.dataset.id;
 if(m==='x'){closeMenu();return}
 if(m==='cat'){T.cat=b.dataset.c;drawMenu();return}
 if(m==='add'){const p=T.products.find(x=>x.id===id);if(!p)return;const x=T.opt[id];
  if(x&&C.opts){if(x.preset_mode==='locked'&&!x.line_note_enabled){b.disabled=true;const r=await C.opts.addPreset(p,1,Cart);b.disabled=false;if(r&&r.error)toast(r.error.message,true);return}
   C.opts.open({productId:id,name:p.name,sink:Cart,addLabel:'Add to round'});return}
  Cart.addLine({product_id:p.id,qty:1,unit:p.price_xcd,name:p.name});return}
 const l=Cart.lines.find(x=>x.lid===id);
 if(m==='inc'&&l){l.qty=Math.min(99,l.qty+1);Cart.key=null;Cart.save();drawMenu();return}
 if(m==='dec'&&l){if(l.qty<=1)Cart.lines=Cart.lines.filter(x=>x!==l);else l.qty--;Cart.key=null;Cart.save();drawMenu();return}
 if(m==='rm'&&l){Cart.lines=Cart.lines.filter(x=>x!==l);Cart.key=null;Cart.save();drawMenu();return}
 if(m==='edit'&&l&&C.opts){C.opts.open({productId:l.product_id,line:{lid:l.lid,qty:l.qty,selections:l.selections,note:l.note},sink:Cart,addLabel:'Add to round'});return}
 if(m==='send')await sendRound()}
async function sendRound(){if(T.sending||!Cart.lines.length||!T.tab)return;T.sending=true;if(!Cart.key){Cart.key=C.uuid();Cart.save()}drawMenu();
 const cart=Cart.lines.map(l=>({product_id:l.product_id,quantity:l.qty,...(l.selections?{selections:l.selections}:{}),...(l.note?{note:l.note}:{})}));
 const r=await rpc('vendor_tab_add_round',{p_tab:T.tab.id,p_cart:cart,p_note:Cart.note||null,p_key:Cart.key,p_channel:'waiter'});
 T.sending=false;
 const err=r.error?r.error.message:(r.data&&r.data.error)?r.data.error:null;
 if(err){drawMenu();const m=$('#tb-merr');if(m){m.hidden=false;m.textContent=transient(r.error)?'Not sent: the connection dropped. Tap Send again (it will not be sent twice).':err}return}
 const d=r.data;Cart.clear();closeMenu();if(d.tab)T.tab=d.tab;
 toast('Round '+d.round_no+' sent to the kitchen · '+xcd(d.total_xcd)+(d.repeat?' (already sent)':''));await after()}

// ---------- dialogs ----------
function dlg(id,inner){let d=document.getElementById(id);if(d)d.remove();d=document.createElement('div');d.className='bd-dlgw';d.id=id;d.innerHTML=inner;document.body.appendChild(d);
 const close=()=>{d.remove();repaint()};d.addEventListener('keydown',e=>{if(e.key==='Escape')close()});d.querySelectorAll('[data-dx]').forEach(b=>b.onclick=close);return {d,close}}
function closeDlg(){const x=T.tab;if(!x)return;const s=x.totals||{},bal=Number(s.balance_xcd)||0;
 if(!x.can_close){toast('A round is still in the kitchen. Mark it Ready (or cancel it) before closing the tab.',true);return}
 const {d,close}=dlg('tb-closed',`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="tb-cht"><h2 id="tb-cht">Close ${esc(x.table_name)} · ${esc(x.party_name||'Guest')}</h2>
  ${totalsHtml(s,true)}
  ${bal>0?`<fieldset class="tb-pm"><legend>How was the bill paid?</legend><label class="opt"><input type="radio" name="tb-m" value="cash"> Cash</label><label class="opt"><input type="radio" name="tb-m" value="card"> Card at the counter</label></fieldset>`:'<p class="muted">Nothing is owed on this tab.</p>'}
  <label>Note (optional)<input id="tb-cnote" maxlength="200"></label>
  <div class="bd-btns"><button class="btn bd-big" type="submit">${bal>0?'Paid '+xcd(bal)+' · close tab':'Close tab'}</button><button class="btn ghost" type="button" data-dx>Back</button></div><p class="notice err" id="tb-cerr" hidden></p></form>`);
 d.querySelector('form').onsubmit=async e=>{e.preventDefault();const m=(d.querySelector('input[name=tb-m]:checked')||{}).value||null,er=d.querySelector('#tb-cerr');
  if(bal>0&&!m){er.hidden=false;er.textContent='Choose cash or card.';return}
  const btn=d.querySelector('button[type=submit]');btn.disabled=true;
  const r=await rpc('vendor_tab_close',{p_tab:x.id,p_method:m,p_note:d.querySelector('#tb-cnote').value.trim()||null});
  if(r.error){btn.disabled=false;er.hidden=false;er.textContent=r.error.message;return}
  T.tab=r.data;close();toast(x.table_name+' closed · '+xcd(r.data.totals.total_xcd)+'. The table is free again.');await after()}}
function payDlg(){const x=T.tab;if(!x)return;const bal=Number(x.totals.balance_xcd)||0;
 const {d,close}=dlg('tb-payd',`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="tb-pt"><h2 id="tb-pt">Part payment · ${esc(x.table_name)}</h2><p class="muted">Balance due ${xcd(bal)}. Record money received now; the rest is paid when you close the tab.</p>
  <label>Amount (EC$)<input id="tb-pa" type="number" min="0.01" max="${bal}" step="0.01" inputmode="decimal" required></label>
  <fieldset class="tb-pm"><legend>How</legend><label class="opt"><input type="radio" name="tb-pm" value="cash" checked> Cash</label><label class="opt"><input type="radio" name="tb-pm" value="card"> Card at the counter</label></fieldset>
  <div class="bd-btns"><button class="btn" type="submit">Record payment</button><button class="btn ghost" type="button" data-dx>Back</button></div><p class="notice err" id="tb-perr" hidden></p></form>`);
 d.querySelector('#tb-pa').focus();
 d.querySelector('form').onsubmit=async e=>{e.preventDefault();const a=Math.round(+d.querySelector('#tb-pa').value*100)/100,er=d.querySelector('#tb-perr');
  if(!(a>0)||a>bal){er.hidden=false;er.textContent='Enter an amount up to '+xcd(bal)+'.';return}
  const r=await rpc('vendor_tab_pay',{p_tab:x.id,p_method:(d.querySelector('input[name=tb-pm]:checked')||{}).value,p_amount:a,p_note:null});
  if(r.error){er.hidden=false;er.textContent=r.error.message;return}T.tab=r.data.tab;close();toast('Recorded '+xcd(a)+'. Balance '+xcd(r.data.tab.totals.balance_xcd));await after()}}
function renameDlg(){const x=T.tab;if(!x)return;
 const {d,close}=dlg('tb-rend',`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="tb-rt2"><h2 id="tb-rt2">${esc(x.table_name)}: name and guests</h2>
  <label>Name for the tab (optional)<input id="tb-rp" maxlength="60" value="${esc(x.party_name||'')}"></label><label>Guests (optional)<input id="tb-rc" type="number" min="1" max="99" value="${x.covers||''}"></label>
  <div class="bd-btns"><button class="btn" type="submit">Save</button><button class="btn ghost" type="button" data-dx>Back</button></div><p class="notice err" id="tb-rerr" hidden></p></form>`);
 d.querySelector('form').onsubmit=async e=>{e.preventDefault();const cv=parseInt(d.querySelector('#tb-rc').value)||null;
  const r=await rpc('vendor_tab_update',{p_tab:x.id,p_party:d.querySelector('#tb-rp').value.trim()||null,p_covers:cv});
  if(r.error){const er=d.querySelector('#tb-rerr');er.hidden=false;er.textContent=r.error.message;return}T.tab=r.data;close();await after()}}
function setupDlg(){const g=T.grid||{};let rows=tables().map(t=>({id:t.id,name:t.name,seats:t.seats,storefront_id:t.storefront_id,active:true,busy:!!t.tab})).concat((g.archived||[]).map(t=>({id:t.id,name:t.name,seats:t.seats,active:false})));
 const sfs=g.storefronts||[];
 const {d,close}=dlg('tb-setd',`<form class="bd-dlg tb-setup" role="dialog" aria-modal="true" aria-labelledby="tb-st2"><h2 id="tb-st2">Tables setup</h2>
  <p class="muted">Name or number each table. Seats are optional. Removing a table keeps its history (you can restore it). A table with an open tab cannot be removed.</p>
  <div id="tb-rows"></div>
  <div class="bd-btns"><button type="button" class="btn ghost" id="tb-addrow">+ Add a table</button><label class="tb-quick">Quick add tables 1 to <input id="tb-qn" type="number" min="1" max="60" value="" placeholder="10"></label><button type="button" class="btn ghost bd-sm" id="tb-qgo">Add</button></div>
  <div class="bd-btns"><button class="btn" type="submit">Save tables</button><button class="btn ghost" type="button" data-dx>Close</button></div><p class="notice" id="tb-smsg" hidden></p></form>`);
 const draw=()=>{d.querySelector('#tb-rows').innerHTML=`<div class="tablewrap tb-setw"><table class="tb-set"><thead><tr><th>Table</th><th>Seats</th>${sfs.length>1?'<th>Location</th>':''}<th></th></tr></thead><tbody>${rows.map((r,i)=>`<tr class="${r.active?'':'off'}"><td><input data-i="${i}" data-f="name" maxlength="30" value="${esc(r.name)}" aria-label="Table name"${r.active?'':' disabled'}></td>
   <td><input data-i="${i}" data-f="seats" type="number" min="1" max="99" value="${r.seats||''}" aria-label="Seats"${r.active?'':' disabled'}></td>
   ${sfs.length>1?`<td><select data-i="${i}" data-f="storefront_id"${r.active?'':' disabled'}><option value="">Any</option>${sfs.map(s=>`<option value="${esc(s.id)}"${r.storefront_id===s.id?' selected':''}>${esc(s.name)}</option>`).join('')}</select></td>`:''}
   <td>${r.active?(r.busy?'<small class="muted">tab open</small>':`<button type="button" class="linkbtn" data-rm="${i}">Remove</button>`):`<button type="button" class="linkbtn" data-rs="${i}">Restore</button>`}</td></tr>`).join('')||'<tr><td colspan="4" class="muted">No tables yet.</td></tr>'}</tbody></table></div>`};
 draw();
 d.addEventListener('input',e=>{const i=e.target.dataset.i;if(i==null)return;const f=e.target.dataset.f;rows[i][f]=f==='seats'?(parseInt(e.target.value)||null):e.target.value});
 d.addEventListener('change',e=>{const i=e.target.dataset.i;if(i!=null&&e.target.dataset.f==='storefront_id')rows[i].storefront_id=e.target.value||null});
 d.addEventListener('click',e=>{const b=e.target;if(b.dataset.rm!=null){const r=rows[+b.dataset.rm];if(r.id)r.active=false;else rows.splice(+b.dataset.rm,1);draw()}if(b.dataset.rs!=null){rows[+b.dataset.rs].active=true;draw()}});
 d.querySelector('#tb-addrow').onclick=()=>{rows.push({name:'',seats:null,active:true});draw();const ins=d.querySelectorAll('#tb-rows input[data-f=name]');if(ins.length)ins[ins.length-1].focus()};
 d.querySelector('#tb-qgo').onclick=()=>{const n=Math.min(60,parseInt(d.querySelector('#tb-qn').value)||0);const have=new Set(rows.filter(r=>r.active).map(r=>r.name.trim().toLowerCase()));for(let i=1;i<=n;i++){const nm='Table '+i;if(!have.has(nm.toLowerCase()))rows.push({name:nm,seats:null,active:true})}draw()};
 d.querySelector('form').onsubmit=async e=>{e.preventDefault();const msg=d.querySelector('#tb-smsg');
  const list=rows.filter(r=>r.id||r.name.trim()).map((r,i)=>({id:r.id||null,name:r.name.trim(),seats:r.seats||null,position:(i+1)*10,active:r.active,storefront_id:r.storefront_id||null}));
  const r=await rpc('vendor_tables_save',{p_vendor:T.S.vid,p_tables:list});msg.hidden=false;
  if(r.error){msg.className='notice err';msg.textContent=r.error.message;return}
  T.grid=r.data;msg.className='notice ok';msg.textContent='Saved.';rows=tables().map(t=>({id:t.id,name:t.name,seats:t.seats,storefront_id:t.storefront_id,active:true,busy:!!t.tab})).concat((T.grid.archived||[]).map(t=>({id:t.id,name:t.name,seats:t.seats,active:false})));draw()}}

// ---------- events ----------
async function pick(tableId){const t=tableOf(tableId);if(!t)return;T.sel={table:t.id,tab:t.tab?t.tab.id:null};T.tab=null;repaint();if(narrow())window.scrollTo(0,0);
 if(t.tab){await loadTab(t.tab.id);repaint()}}
async function openTabById(tabId){if(T.S)T.S.mode='tables';LS.set('cc_board_mode','tables');T.sel={table:null,tab:tabId};T.tab=null;repaint();const x=await loadTab(tabId);if(x)T.sel.table=x.table_id;repaint()}
document.addEventListener('submit',async e=>{const f=e.target.closest('[data-tbform]');if(!f)return;e.preventDefault();
 if(f.dataset.tbform==='open'&&T.sel){const b=f.querySelector('button[type=submit]');b.disabled=true;
  const r=await rpc('vendor_tab_open',{p_table:T.sel.table,p_party:$('#tb-party').value.trim()||null,p_covers:parseInt($('#tb-covers').value)||null});
  if(r.error){b.disabled=false;toast(r.error.message.replace(/^TAB_OPEN: /,''),true);await after();return}
  T.tab=r.data;T.sel.tab=r.data.id;await after();toast('Tab open on '+r.data.table_name+'. Add the first round.')}});
document.addEventListener('click',async e=>{const b=e.target.closest('[data-tb]');if(!b||!main()||!main().contains(b))return;const k=b.dataset.tb,id=b.dataset.id;
 if(k==='pick'){await pick(id);return}
 if(k==='back'){T.sel=null;T.tab=null;repaint();return}
 if(k==='setup'){setupDlg();return}
 if(k==='gotab'){await openTabById(b.dataset.tab);return}
 if(k==='receipt'){T.sel={table:null,tab:id};T.tab=null;repaint();await loadTab(id);repaint();return}
 if(k==='menu'){openMenu();return}
 if(k==='close'){closeDlg();return}
 if(k==='pay'){payDlg();return}
 if(k==='rename'){renameDlg();return}
 if(k==='pdf'){if(!C.orderPdf||!C.orderPdf.tab){toast('PDF is not available on this page',true);return}C.orderPdf.tab(T.tab,{},b,$('#tb-msg'));return}
 if(T.busy)return;T.busy=true;b.disabled=true;
 try{
  if(k==='serve'||k==='serve1'){const r=await rpc('vendor_tab_serve',{p_item:id,p_qty:k==='serve1'?1:null,p_key:C.uuid()});
   if(r.error)toast(r.error.message,true);else{const it=(T.tab.rounds||[]).flatMap(x=>x.items).find(i=>i.id===id);toast('Served'+(it?' '+(k==='serve1'?1:it.quantity-it.delivered_qty)+'× '+it.product_name:''),false,{serve:r.data.serve_id})}}
  else if(k==='serveall'){const r=await rpc('vendor_tab_serve_ticket',{p_order:id});if(r.error)toast(r.error.message,true);else toast('Whole round served',false,{batch:r.data.batch})}
  else if(k==='undo'){const r=await rpc('vendor_tab_serve_undo',{p_serve:id,p_batch:null});if(r.error)toast(r.error.message,true);else toast('Undone')}
  else if(k==='ready'){const r=await T.S.sb.from('orders').update({status:'ready'}).eq('id',id).select('id');if(r.error||!(r.data||[]).length)toast((r.error&&r.error.message)||'Could not mark it ready',true);else toast('Round marked Ready')}
  await after();if(C.board&&C.board.refresh)C.board.refresh()}
 finally{T.busy=false}});

// labels the board uses for dine-in tickets
function label(o){return o.table_name||'Dine-in'}
C.tabs={init,load,html,label,openTab:openTabById,ready:()=>T.ok,canManage:()=>!!(T.grid&&T.grid.can_manage),openCount,_t:T,_cart:Cart};
})();

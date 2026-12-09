// v1.32 Order Board (Pizzeria plan, Phase 1): a tablet-first screen for taking orders. Left rail New / Preparing / Ready, the chosen
// ticket on the right (name, Pickup or Delivery, items with pizza halves, notes). New orders get a suggested wait (shop ready time + a
// few minutes per ticket already being made); Accept with that wait or change it, +5 / +10 later, Decline with a short reason the
// customer sees, Ready, Collected. Phones get one stacked list; wide screens can switch to columns. Sound and flash for new orders
// (sound only after the first tap, with mute). Live updates through CC.live, plus polling and a retry queue on a poor connection.
// Server side: supabase/order_board_v1_32.sql (vendor_board, vendor_order_accept, vendor_order_set_eta, vendor_order_decline).
// v1.36 payment tracking: every ticket shows Unpaid / Part paid / Paid, with Paid · Cash / Card / Other buttons (a confirm step), who marked it and when,
// and Undo; an Unpaid filter and count. Tracking only: no money moves. Orders paid online by card or the old test wallet show Paid by themselves.
// Server side: vendor_record_payment (offline_payments.sql) and supabase/order_payment_tracking_v1_36.sql (vendor_board_payments, vendor_board_undo_payment).
// v1.33 (Phase 2): an Orders | Tables switch (tabs.js draws the Tables view); dine-in tickets show their table and round, served
// progress, and Ready -> "Served · clear". Server side for tables: supabase/tables_tabs_v1_33.sql.
(function(){
const C=window.CC;if(!C)return;
const esc=C.esc,$=s=>document.querySelector(s),main=()=>document.querySelector('main');
const TZ='America/Grenada';
const tm=d=>d?new Date(d).toLocaleTimeString('en-US',{timeZone:TZ,hour:'numeric',minute:'2-digit'}):'';
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'})+' AST':'';
const mins=ms=>Math.round(ms/60000);
const num=v=>Number(v)||0,c$=x=>'EC$'+num(x).toFixed(2);
const METH={cash:'Cash',card:'Card',other:'Other',bank:'Bank transfer',wallet:'CC Pay',gift_card:'Gift card',card_online:'Card (online)'};
const PAYBTN=['cash','card','other'];
const ago=d=>{const m=mins(Date.now()-new Date(d));return m<1?'just now':m<60?m+' min ago':Math.floor(m/60)+' h '+(m%60)+' min ago'};
const LS={get(k,d){try{const v=localStorage.getItem(k);return v==null?d:JSON.parse(v)}catch(e){return d}},set(k,v){try{localStorage.setItem(k,JSON.stringify(v))}catch(e){}}};
const OPEN=['placed','confirmed','ready','out_for_delivery'];
const missing=m=>/Could not find the function|schema cache|PGRST202|does not exist/i.test(m||'');
const transient=e=>!navigator.onLine||/fetch|network|timeout|load failed|offline|503|502|504|ECONN/i.test((e&&(e.message||e))||'');
const S={sb:null,user:null,vid:null,access:[],info:null,orders:[],done:[],pay:{},payRpc:true,sel:null,seen:null,flash:new Set(),
 view:LS.get('cc_board_view','split'),mode:LS.get('cc_board_mode','orders'),filter:'all',muted:LS.get('cc_board_mute',false),awake:LS.get('cc_board_awake',true),started:false,
 q:[],busy:false,conn:'ok',lastOk:0,loading:false,again:false,wake:null,ac:null,err:'',draft:{},phoneDetail:false,timer:null};
const qkey=()=>'cc_board_q_'+S.vid;
const narrow=()=>window.matchMedia('(max-width:759px)').matches;

// ---------- data ----------
async function loadInfo(){const r=await S.sb.rpc('vendor_board',{p_vendor:S.vid});if(r.error)throw r.error;S.info=r.data;if(C.tabs&&!C.tabs.ready())await C.tabs.init(S)}
async function loadOrders(){
 const a=await S.sb.from('orders').select('*,order_items(*)').eq('vendor_id',S.vid).in('status',OPEN).order('created_at',{ascending:true});
 if(a.error)throw a.error;
 const b=await S.sb.from('orders').select('*,order_items(*)').eq('vendor_id',S.vid).in('status',['completed','cancelled']).order('status_updated_at',{ascending:false}).limit(30);
 const cut=Date.now()-12*36e5;
 const onBoard=o=>{const ids=(S.info&&S.info.board_storefronts)||[];
  if(!S.info||(S.info.board_storefronts==null&&S.info.include_unassigned==null))return true; // older SQL: show all
  if(o.storefront_id)return ids.some(s=>s.id===o.storefront_id);
  return !!S.info.include_unassigned};
 const before=S.seen;S.orders=(a.data||[]).filter(onBoard);S.done=((b&&b.data)||[]).filter(o=>new Date(o.status_updated_at||o.created_at).getTime()>cut).filter(onBoard);
 const fresh=S.orders.filter(o=>o.status==='placed'&&before&&!before.has(o.id));
 S.seen=new Set([...(before||[]),...S.orders.map(o=>o.id)]);
 if(fresh.length)announce(fresh);
 if(S.sel&&!S.orders.some(o=>o.id===S.sel)&&!S.done.some(o=>o.id===S.sel))S.sel=null;
 if(!S.sel&&!narrow()){const f=group(S.orders);S.sel=((f.newq[0]||f.prep[0]||f.ready[0])||{}).id||null}}
// who marked an order paid and when (live ledger rows of orders that have a manual payment); the Undo flag comes from the server
async function loadPay(){
 const ids=[...S.orders,...S.done].filter(o=>num(o.amount_paid_xcd)>0&&o.payment_status!=='paid').map(o=>o.id);
 if(!ids.length){S.pay={};return}
 let rows=null;
 if(S.payRpc){const r=await S.sb.rpc('vendor_board_payments',{p_vendor:S.vid,p_orders:ids});
  if(!r.error)rows=r.data||[];else if(missing(r.error.message))S.payRpc=false;else if(transient(r.error))throw r.error;else return}
 if(!S.payRpc){const r=await S.sb.from('order_payments').select('*').in('order_id',ids).eq('voided',false).order('created_at',{ascending:true});
  if(r.error){if(transient(r.error))throw r.error;return}rows=(r.data||[]).map(p=>({...p,by_name:null,can_undo:false}))}
 const m={};rows.forEach(p=>(m[p.order_id]=m[p.order_id]||[]).push(p));S.pay=m}
async function refresh(why){if(S.loading){S.again=true;return}S.loading=true;
 try{if(why==='full'||!S.info)await loadInfo();await loadOrders();await loadPay();if(C.tabs&&C.tabs.ready())await C.tabs.load();S.lastOk=Date.now();setConn(S.q.length?'queue':'ok');S.err=''}
 catch(e){if(transient(e))setConn('offline');else S.err=(e&&e.message)||'Could not load orders'}
 finally{S.loading=false;paint();if(S.again){S.again=false;setTimeout(()=>refresh(),50)}}}
let rT=null;const soon=why=>{clearTimeout(rT);rT=setTimeout(()=>refresh(why),250)};

// ---------- new-order alert ----------
function beep(){if(!S.started||S.muted)return;try{const ac=S.ac||(S.ac=new (window.AudioContext||window.webkitAudioContext)());if(ac.state==='suspended')ac.resume();
 const t0=ac.currentTime;[[880,0],[1175,.18],[880,.5],[1175,.68]].forEach(([f,t])=>{const o=ac.createOscillator(),g=ac.createGain();o.type='sine';o.frequency.value=f;g.gain.setValueAtTime(.0001,t0+t);g.gain.exponentialRampToValueAtTime(.35,t0+t+.02);g.gain.exponentialRampToValueAtTime(.0001,t0+t+.16);o.connect(g).connect(ac.destination);o.start(t0+t);o.stop(t0+t+.18)})}catch(e){}
 window.__boardBeeps=(window.__boardBeeps||0)+1}
function announce(list){list.forEach(o=>S.flash.add(o.id));beep();try{if(navigator.vibrate)navigator.vibrate([200,100,200])}catch(e){}
 document.body.classList.add('bd-flashing');setTimeout(()=>document.body.classList.remove('bd-flashing'),2600);
 setTimeout(()=>{list.forEach(o=>S.flash.delete(o.id));paint()},20000)}
async function keepAwake(on){try{if(!on){if(S.wake){await S.wake.release();S.wake=null}return}
 if('wakeLock' in navigator&&document.visibilityState==='visible'&&!S.wake){S.wake=await navigator.wakeLock.request('screen');S.wake.addEventListener('release',()=>{S.wake=null})}}catch(e){}}

// ---------- actions (queued, retried on a poor connection) ----------
const LABEL={accept:'Accept',eta:'New ready time',decline:'Decline',status:'Status',pay:'Payment',unpay:'Undo payment'};
function enqueue(a){a.qid=C.uuid();a.tries=0;S.q.push(a);LS.set(qkey(),S.q);paint();pump()}
async function send(a){
 if(a.kind==='accept')return S.sb.rpc('vendor_order_accept',{p_order:a.oid,p_minutes:a.minutes});
 if(a.kind==='eta'){const m=Math.max(1,Math.ceil((a.target-Date.now())/60000));return S.sb.rpc('vendor_order_set_eta',{p_order:a.oid,p_minutes:m})}
 if(a.kind==='decline')return S.sb.rpc('vendor_order_decline',{p_order:a.oid,p_reason:a.reason,p_note:a.note||null});
 if(a.kind==='pay'){const r=await S.sb.rpc('vendor_record_payment',{p_order:a.oid,p_kind:'full',p_amount:null,p_method:a.method,p_note:null});
  // a retry after a poor connection may find it already recorded: that is success, never a second payment
  if(r.error&&/already paid in full/i.test(r.error.message||''))return {data:{repeat:true},error:null};return r}
 if(a.kind==='unpay')return S.sb.rpc('vendor_board_undo_payment',{p_order:a.oid});
 if(a.kind==='status'){const o=find(a.oid);if(o&&o.status===a.to)return {data:[o],error:null};
  const r=await S.sb.from('orders').update({status:a.to}).eq('id',a.oid).select('id,status');if(!r.error&&!(r.data||[]).length)return {error:{message:'You cannot change this order (it may have moved on, or you do not have permission).'}};return r}}
async function pump(){if(S.busy||!S.q.length)return;S.busy=true;
 try{while(S.q.length){const a=S.q[0];let r;try{r=await send(a)}catch(e){r={error:{message:(e&&e.message)||'Network error'}}}
  if(r&&r.error&&transient(r.error)){a.tries++;LS.set(qkey(),S.q);setConn('queue');paint();const wait=Math.min(30000,2000*Math.pow(2,Math.min(a.tries-1,4)));
   await new Promise(res=>{S.retryRes=res;setTimeout(res,wait)});continue}
  S.q.shift();LS.set(qkey(),S.q);if(a.kind==='accept'&&!(r&&r.error))delete S.draft[a.oid];
  if(r&&r.error){toast(a.kind==='unpay'&&missing(r.error.message)?'Undo needs the v1.36 database update (order_payment_tracking_v1_36.sql).':a.kind==='pay'&&missing(r.error.message)?'Payments are not switched on yet (offline_payments.sql has not been run in Supabase).':missing(r.error.message)?'The Order Board needs the v1.32 database update (order_board_v1_32.sql).':(r.error.message||'Something went wrong'),true)}
  else if(a.kind==='pay')toast('Marked '+(a.num||'')+' paid');
  else if(a.kind==='unpay')toast(r.data&&r.data.repeat?'Nothing to undo for '+(a.num||''):'Payment undone for '+(a.num||'')+'. It is Unpaid again.');
  else if(a.kind==='accept')toast('Accepted '+(a.num||'')+(r.data&&r.data.ready_estimate_at?' · ready around '+tm(r.data.ready_estimate_at)+' AST':''));
  else if(a.kind==='decline')toast('Declined '+(a.num||'')+'. The customer has been told why.');
  else if(a.kind==='eta'&&r.data&&r.data.ready_estimate_at)toast('Ready time now '+tm(r.data.ready_estimate_at)+' AST');
  setConn('ok');await refresh()}}
 finally{S.busy=false;paint()}}
const pendingFor=id=>S.q.filter(a=>a.oid===id);
function setConn(c){S.conn=c}

// ---------- grouping ----------
function group(list){const newq=[],prep=[],ready=[];
 list.forEach(o=>{if(o.status==='placed')newq.push(o);else if(o.status==='confirmed')prep.push(o);else ready.push(o)});
 const etaSort=(a,b)=>new Date(a.ready_estimate_at||a.created_at)-new Date(b.ready_estimate_at||b.created_at);
 prep.sort(etaSort);return {newq,prep,ready}}
const find=id=>S.orders.find(o=>o.id===id)||S.done.find(o=>o.id===id);
// suggestion on the device, same formula as _board_suggest (the server value is the fallback before the first load)
function suggest(){const s=(S.info&&S.info.suggest)||{base:20,per_ticket:3,cap:30};const n=S.orders.filter(o=>o.status==='confirmed').length;
 return Math.min(600,(s.base||20)+Math.min(s.cap==null?30:s.cap,(s.per_ticket==null?3:s.per_ticket)*n))}
const dine=o=>o.fulfilment==='dine_in';
const chan=o=>dine(o)?(C.tabs?C.tabs.label(o):(o.table_name||'Dine-in')):o.fulfilment==='delivery'?'Delivery':'Pickup';
const chCls=o=>dine(o)?'dine':o.fulfilment==='delivery'?'del':'pick';
const served=o=>{const it=o.order_items||[];return {n:it.reduce((a,i)=>a+(i.quantity||1),0),d:it.reduce((a,i)=>a+(i.delivered_qty||0),0)}};
const items=o=>(o.order_items||[]).reduce((n,i)=>n+(i.quantity||1),0);
function etaText(o){if(!o.ready_estimate_at)return '';const m=mins(new Date(o.ready_estimate_at)-Date.now());
 return m>=1?'ready in '+m+' min':m>-1?'due now':Math.abs(m)+' min late'}
const late=o=>o.status==='confirmed'&&o.ready_estimate_at&&new Date(o.ready_estimate_at)<Date.now()-60000;

// ---------- painting ----------
function railItem(o){const p=pendingFor(o.id).length;const cls=['bd-ri','st-'+o.status];if(o.id===S.sel)cls.push('on');if(S.flash.has(o.id))cls.push('flash');if(late(o))cls.push('late');
 const sv=dine(o)?served(o):null;
 const sub=o.status==='placed'?(o.is_catering?'Catering · '+dt(o.scheduled_for):o.placed_while_closed?'Waiting for opening':ago(o.created_at)):o.status==='confirmed'?etaText(o):(o.status==='out_for_delivery'?'Out for delivery':o.status==='completed'?(dine(o)?'Served':o.fulfilment==='delivery'?'Delivered':'Collected')+' · '+ago(o.status_updated_at||o.created_at):'Ready · '+ago(o.status_updated_at||o.created_at)+(sv?' · '+(sv.d>=sv.n?'all served':sv.d+'/'+sv.n+' served'):''));
 return `<button type="button" class="${cls.join(' ')}" data-sel="${esc(o.id)}" aria-pressed="${o.id===S.sel}"><span class="bd-rn">${esc(o.order_number||'')}</span><span class="bd-rname">${esc(o.contact_name||'Customer')}</span>${payTag(o)}
  <span class="bd-rmeta"><span class="bd-ch ch-${chCls(o)}">${esc(chan(o))}${dine(o)&&o.round_no?' · R'+o.round_no:''}</span> ${items(o)} item${items(o)===1?'':'s'} · ${esc(sub)}</span>${p?'<span class="bd-pend">Sending…</span>':''}</button>`}
function railGroup(key,title,list,empty){return `<section class="bd-rg" data-g="${key}"><h2>${title} <span class="bd-cnt">${list.length}</span></h2>${list.length?list.map(railItem).join(''):`<p class="bd-empty">${empty}</p>`}</section>`}
// ---------- payment tracking (v1.36) ----------
// k: paid | partial | unpaid (recorded by the shop) | online (paid by card online) | wallet (old test wallet) | refunded | awaiting (online card not paid yet)
function payState(o){const tot=num(o.total_xcd),pd=num(o.amount_paid_xcd),due=Math.max(0,Math.round((tot-pd)*100)/100);
 if(o.payment_status==='refunded')return {k:'refunded',due:0,auto:true};
 if(o.payment_status==='paid')return {k:o.payment_method==='pay_card_online'?'online':'wallet',due:0,auto:true};
 if(o.payment_method==='pay_card_online')return {k:'awaiting',due:tot,auto:true};
 if(tot<=0)return {k:'paid',due:0,free:true};
 const st=o.offline_status||'unpaid';return {k:st==='paid'?'paid':st==='partial'?'partial':'unpaid',due:st==='paid'?0:due}}
const owes=o=>{if(o.status==='cancelled')return false;const k=payState(o).k;return k==='unpaid'||k==='partial'};
const unpaidList=()=>[...S.orders,...S.done].filter(owes).sort((a,b)=>new Date(a.created_at)-new Date(b.created_at));
const PTXT={paid:'Paid',partial:'Part paid',unpaid:'Unpaid',online:'Paid online by card',wallet:'Paid with CC Pay',refunded:'Refunded',awaiting:'Awaiting card payment'};
const PCLS={paid:'paid',online:'paid',wallet:'paid',partial:'part',unpaid:'unpaid',refunded:'ref',awaiting:'unpaid'};
const payTag=o=>{if(o.status==='cancelled')return '';const p=payState(o),k=p.k==='online'||p.k==='wallet'?'paid':p.k;if(k==='awaiting'||k==='refunded')return '';return `<span class="bd-rpay pt-${k}">${PTXT[k]}</span>`};
const whenTxt=d=>{const t=new Date(d),day=x=>x.toLocaleDateString('en-US',{timeZone:TZ});return (day(t)===day(new Date())?tm(d):dt(d).replace(' AST',''))+' AST'};
function payPanel(o,can,dis){if(o.status==='cancelled')return '';
 const p=payState(o),rows=(S.pay[o.id]||[]).filter(r=>!r.voided),k=p.k;
 const pill=`<span class="pp pp-${PCLS[k]}"><span>${PTXT[k]}</span>${k==='partial'||k==='unpaid'?` · <b>${c$(p.due)}</b> <span>due</span>`:''}</span>`;
 let body='';
 if(k==='online'||k==='wallet')body=`<p class="muted">${k==='online'?'Paid online by card. Nothing to record here.':'Paid from the CC Pay test wallet. Nothing to record here.'}</p><p class="muted"><small>Refunds are done from the order card in your dashboard.</small></p>`;
 else if(k==='refunded')body='<p class="muted">This order was refunded.</p>';
 else if(k==='awaiting')body='<p class="muted">The customer has not finished paying by card online yet.</p>';
 else if(p.free)body='<p class="muted">Nothing to pay on this order.</p>';
 if(rows.length)body+=`<ul class="bd-pays">${rows.map(r=>`<li><b>${esc(METH[r.method]||r.method)}</b> <span class="bd-pamt">${c$(r.amount_xcd)}</span><span class="bd-pwho"><span>Recorded</span> <time>${esc(whenTxt(r.created_at))}</time>${r.by_name?` <span>by</span> <b data-i18n-skip>${esc(r.by_name)}</b>`:''}</span></li>`).join('')}</ul>`;
 const manual=rows.length&&rows.every(r=>['cash','card','bank','other'].includes(r.method));
 if(can&&(k==='unpaid'||k==='partial')){
  body+=`<div class="bd-btns bd-payb">${PAYBTN.map(m=>`<button type="button" class="btn ${m==='cash'?'':'alt '}bd-big" data-pay="${m}"${dis}><span aria-hidden="true">${m==='cash'?'💵':m==='card'?'💳':'🧾'}</span> <span>Paid</span> · <span>${METH[m]}</span></button>`).join('')}</div>
   ${k==='partial'?`<p class="muted"><small>Records the rest, ${c$(p.due)}.</small></p>`:''}<p class="muted"><small>Tracking only: this records that the customer paid you in person. No money moves in the app.</small></p>`}
 if(manual&&can){
  if(S.payRpc&&rows.every(r=>r.can_undo))body+=`<div class="bd-btns"><button type="button" class="btn ghost bd-sm bd-undo" data-unpay="1"${dis}>Undo</button></div>`;
  else if(S.payRpc)body+='<p class="muted"><small>This payment can no longer be undone here. Ask the owner or a sub-admin.</small></p>'}
 if(o.tab_id&&(k==='unpaid'||k==='partial'))body+='<p class="muted"><small>Table tickets can also be paid together as one bill on the Tables view.</small></p>';
 return `<section class="bd-pay pay-${PCLS[k]}" aria-label="Payment"><div class="bd-payh"><h3>Payment</h3>${pill}</div>${body}</section>`}
function payDlg(o,method){const p=payState(o);const d=document.createElement('div');d.className='bd-dlgw';d.id='bd-payd';
 d.innerHTML=`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="bd-payt"><h2 id="bd-payt">Mark as paid?</h2>
  <p><b>${esc(o.order_number||'')}</b> · ${esc(o.contact_name||'Customer')}</p>
  <dl class="bd-pdl"><div><dt>Amount</dt><dd>${c$(p.due)}</dd></div><div><dt>Paid by</dt><dd>${esc(METH[method]||method)}</dd></div></dl>
  <p class="muted">This only records that you were paid in person. No money moves in the app. You can undo it from this order.</p>
  <div class="bd-btns"><button class="btn bd-big" type="submit" id="bd-payok">Mark as paid</button><button class="btn ghost" type="button" id="bd-payx">Back</button></div></form>`;
 document.body.appendChild(d);const close=()=>d.remove();d.querySelector('#bd-payx').onclick=close;d.addEventListener('keydown',e=>{if(e.key==='Escape')close()});
 d.addEventListener('click',e=>{if(e.target===d)close()});
 d.querySelector('form').onsubmit=e=>{e.preventDefault();enqueue({kind:'pay',oid:o.id,num:o.order_number,method});close()};
 d.querySelector('#bd-payok').focus()}
function undoDlg(o){const rows=(S.pay[o.id]||[]).filter(r=>!r.voided);const d=document.createElement('div');d.className='bd-dlgw';d.id='bd-undod';
 d.innerHTML=`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="bd-undot"><h2 id="bd-undot">Undo this payment?</h2>
  <p><b>${esc(o.order_number||'')}</b> · ${esc(o.contact_name||'Customer')}</p>
  <ul class="bd-pays">${rows.map(r=>`<li><b>${esc(METH[r.method]||r.method)}</b> <span class="bd-pamt">${c$(r.amount_xcd)}</span><span class="bd-pwho"><span>Recorded</span> <time>${esc(whenTxt(r.created_at))}</time>${r.by_name?` <span>by</span> <b data-i18n-skip>${esc(r.by_name)}</b>`:''}</span></li>`).join('')}</ul>
  <p class="muted"><span>The order goes back to Unpaid. The record stays in the payment history, marked void.</span>${o.consumer_id?' <span>The customer is told the payment record was corrected.</span>':''}</p>
  <div class="bd-btns"><button class="btn bd-big" type="submit" id="bd-undook">Undo payment</button><button class="btn ghost" type="button" id="bd-undox">Back</button></div></form>`;
 document.body.appendChild(d);const close=()=>d.remove();d.querySelector('#bd-undox').onclick=close;d.addEventListener('keydown',e=>{if(e.key==='Escape')close()});
 d.addEventListener('click',e=>{if(e.target===d)close()});
 d.querySelector('form').onsubmit=e=>{e.preventDefault();enqueue({kind:'unpay',oid:o.id,num:o.order_number});close()};
 d.querySelector('#bd-undox').focus()}

function detail(o){if(!o)return `<div class="bd-none"><p>${S.orders.length?'Pick a ticket on the left.':'No open orders right now. New orders show up here by themselves.'}</p></div>`;
 const pend=pendingFor(o.id),can=S.info&&S.info.can_update,dis=pend.length||!can?' disabled':'';
 const sg=suggest();
 let act='';
 if(!can)act='<p class="muted">You can view orders here. Ask the shop owner for order permissions to accept or change them.</p>';
 else if(o.status==='placed')act=`<div class="bd-acc"><div class="bd-sug">Suggested wait <b>${sg} min</b><small>${esc(sugWhy())}</small></div>
   <div class="bd-mins"><button type="button" class="btn ghost bd-sm" data-adj="-5"${dis}>−5</button><label class="bd-ml"><input id="bd-min" type="number" inputmode="numeric" min="1" max="600" value="${S.draft[o.id]||sg}" aria-label="Wait in minutes"> min</label><button type="button" class="btn ghost bd-sm" data-adj="5"${dis}>+5</button><button type="button" class="btn ghost bd-sm" data-adj="10"${dis}>+10</button></div>
   <div class="bd-btns"><button type="button" class="btn bd-big" id="bd-accept"${dis}>Accept · ready in <span id="bd-acc-m">${S.draft[o.id]||sg}</span> min</button><button type="button" class="btn ghost" id="bd-decline"${dis}>Decline…</button></div></div>`;
 else if(o.status==='confirmed')act=`<div class="bd-eta${late(o)?' late':''}"><span>Ready around</span><b>${esc(tm(o.ready_estimate_at))} AST</b><small>${esc(etaText(o))}</small></div>
   <div class="bd-mins"><span class="muted">More time:</span><button type="button" class="btn ghost bd-sm" data-add="5"${dis}>+5 min</button><button type="button" class="btn ghost bd-sm" data-add="10"${dis}>+10 min</button><button type="button" class="btn ghost bd-sm" data-add="-5"${dis}>−5 min</button><button type="button" class="btn ghost bd-sm" id="bd-seteta"${dis}>Set…</button></div>
   <div class="bd-btns"><button type="button" class="btn alt bd-big" data-to="ready"${dis}>Ready</button><button type="button" class="btn ghost" id="bd-decline"${dis}>Cancel order…</button></div>`;
 else if(o.status==='ready')act=`<div class="bd-btns"><button type="button" class="btn bd-big" data-to="${o.fulfilment==='delivery'?'out_for_delivery':'completed'}"${dis}>${o.fulfilment==='delivery'?'Out for delivery':dine(o)?'Served · clear':'Collected'}</button><button type="button" class="btn ghost" id="bd-decline"${dis}>Cancel order…</button></div>`;
 else if(o.status==='out_for_delivery')act=`<div class="bd-btns"><button type="button" class="btn bd-big" data-to="completed"${dis}>Delivered</button></div>`;
 else if(o.status==='cancelled')act=`<p class="bd-reason"><b>Declined:</b> ${esc(reasonText(o.cancel_reason)||'no reason given')}${o.cancel_note?' · “'+esc(o.cancel_note)+'”':''}</p>`;
 const paid=C.payPill?C.payPill(o):'';
 return `<article class="bd-tk st-${o.status}"><div class="bd-th"><div><div class="bd-num">${esc(o.order_number||'')}</div><h2 class="bd-name">${esc(o.contact_name||'Customer')}</h2></div>
  <div class="bd-tags"><span class="bd-ch ch-${chCls(o)} big">${esc(chan(o))}${dine(o)&&o.round_no?' · Round '+o.round_no:''}</span>${C.stPill?C.stPill(o.status):''}</div></div>
  <p class="bd-meta">Ordered ${esc(tm(o.created_at))} AST (${esc(ago(o.created_at))})${o.contact_phone?` · <a href="tel:${esc(o.contact_phone)}">${esc(o.contact_phone)}</a>`:''}${o.storefront_name?' · '+esc(o.storefront_name):''} · EC$${esc(Number(o.total_xcd||0).toFixed(2))} ${paid}</p>
  ${o.fulfilment==='delivery'&&o.delivery_address?`<p class="bd-meta">Deliver to: ${esc(o.delivery_address)}</p>`:''}
  ${o.is_catering?`<p class="kt-cat"><b>CATERING</b> for ${esc(dt(o.scheduled_for))}</p>`:''}
  ${o.placed_while_closed&&o.status==='placed'?'<p class="pill waitopen">Waiting for opening</p>':''}
  ${pend.length?`<p class="bd-sending">Sending: ${pend.map(a=>LABEL[a.kind]).join(', ')}${S.conn==='queue'?' (will retry when the connection is back)':''}…</p>`:''}
  ${dine(o)?(()=>{const v=served(o);return `<p class="bd-meta bd-dine">Dine-in · ${v.d>=v.n?'everything served':v.d+' of '+v.n+' items served'}${o.tab_id&&C.tabs&&C.tabs.ready()?` · <button type="button" class="linkbtn" data-tb="gotab" data-tab="${esc(o.tab_id)}">Open the table tab</button>`:''}</p>`})():''}
  ${act}
  ${payPanel(o,can,dis)}
  ${o.discount_source==='deal'&&o.discount_label?`<p class="kt-deal">Deal: ${esc(o.discount_label)}</p>`:''}
  <ul class="kt-items bd-items">${(o.order_items||[]).map(C.kitchen?C.kitchen.itemHtml:()=>'').join('')}</ul>
  ${o.notes?`<div class="kt-note">Order note: ${esc(o.notes)}</div>`:''}</article>`}
function sugWhy(){const s=(S.info&&S.info.suggest)||{};const n=S.orders.filter(o=>o.status==='confirmed').length;const extra=suggest()-(s.base||20);
 return `${s.base||20} min shop time${s.ready_minutes_set===false?' (default)':''}${n?` + ${extra} min for ${n} ticket${n===1?'':'s'} being made`:''}`}
function reasonText(k){const r=((S.info&&S.info.reasons)||[]).find(x=>x.k===k);return r?r.t:k}
function kanCard(o){return `<div class="bd-kc${S.flash.has(o.id)?' flash':''}${late(o)?' late':''}">${railItem(o)}${o.id===S.sel?detail(o):''}</div>`}
function paint(){const m=main();if(!m||!S.vid)return;
 const g=group(S.orders),n=g.newq.length,unp=unpaidList(),owed=unp.reduce((a,o)=>a+payState(o).due,0);
 document.title=(n?'('+n+') ':'')+'Order board · '+((S.info&&S.info.vendor_name)||'Carriacou Connect');
 const bar=`<div class="bd-bar"><div class="bd-ttl"><h1>Order board</h1>${S.access.length>1?`<select id="bd-shop" aria-label="Business">${S.access.map(a=>`<option value="${esc(a.vendor_id)}"${a.vendor_id===S.vid?' selected':''}>${esc(a.vendor_name)}</option>`).join('')}</select>`:`<span class="bd-shopn">${esc((S.info&&S.info.vendor_name)||'')}</span>`}
   ${unp.length?`<button type="button" class="bd-unp" data-f="unpaid" title="Show unpaid orders"><span>Unpaid</span> <b>${unp.length}</b> · <span>${c$(owed)}</span></button>`:''}
   <span class="bd-conn c-${S.conn}" id="bd-conn">${S.conn==='offline'?'Offline · retrying':S.conn==='queue'?'Connection poor · '+S.q.length+' waiting to send':C.live&&C.live.state==='live'?'Live':'Checking every 20 s'}</span></div>
  <div class="bd-tools"><button type="button" class="btn ghost bd-sm" id="bd-mute" aria-pressed="${S.muted}">${S.muted?'🔇 Sound off':'🔔 Sound on'}</button>
   <button type="button" class="btn ghost bd-sm bd-wide" id="bd-view">${S.view==='kanban'?'Split view':'Columns'}</button>
   <button type="button" class="btn ghost bd-sm" id="bd-print">Print</button>
   ${S.info&&S.info.can_settings?'<button type="button" class="btn ghost bd-sm" id="bd-set">Wait settings</button>':''}
   ${C.tabs&&C.tabs.ready()&&C.tabs.canManage()?'<button type="button" class="btn ghost bd-sm" data-tb="setup">Tables setup</button>':''}
   <button type="button" class="btn ghost bd-sm" id="bd-full">Full screen</button>
   <a class="btn ghost bd-sm" href="dashboard-vendor.html${S.vid?'?v='+encodeURIComponent(S.vid):''}#orders">Orders</a></div></div>`;
 const warn=`${S.err?`<div class="notice err">${esc(S.err)}</div>`:''}${S.info&&!S.info.open_now?'<div class="notice">The shop is closed right now. New orders wait for opening.</div>':''}${S.info&&S.info.vendor_status&&S.info.vendor_status!=='approved'?`<div class="notice">This business is ${esc(S.info.vendor_status)}.</div>`:''}`;
 const tabsOn=!!(C.tabs&&C.tabs.ready());if(!tabsOn&&S.mode==='tables')S.mode='orders';
 const modes=tabsOn?`<div class="bd-modes" role="tablist" aria-label="Board view"><button type="button" role="tab" class="bd-mode${S.mode==='orders'?' on':''}" data-mode="orders" aria-selected="${S.mode==='orders'}">Orders <b>${S.orders.length}</b></button><button type="button" role="tab" class="bd-mode${S.mode==='tables'?' on':''}" data-mode="tables" aria-selected="${S.mode==='tables'}">Tables <b>${C.tabs.openCount()} open</b></button></div>`:'';
 const chips=`<div class="bd-chips" role="tablist">${[['all','All',S.orders.length],['placed','New',n],['confirmed','Preparing',g.prep.length],['ready','Ready',g.ready.length],['unpaid','Unpaid',unp.length],['done','Done',S.done.length]].map(([k,t,c])=>`<button type="button" role="tab" class="bd-chip${S.filter===k?' on':''}" data-f="${k}" aria-selected="${S.filter===k}">${t} <b>${c}</b></button>`).join('')}</div>`;
 const showG=k=>S.filter==='all'||S.filter===k;
 const rail=`${chips}${showG('placed')?railGroup('placed','New',g.newq,'No new orders'):''}${showG('confirmed')?railGroup('confirmed','Preparing',g.prep,'Nothing being made'):''}${showG('ready')?railGroup('ready','Ready',g.ready,'Nothing waiting for pickup'):''}${S.filter==='unpaid'?railGroup('unpaid','Unpaid',unp,'Everything is paid'):''}${S.filter==='done'?railGroup('done','Done (last 12 hours)',S.done,'Nothing finished yet today'):''}`;
 let body;
 if(S.mode==='tables'&&tabsOn)body=C.tabs.html();
 else if(S.view==='kanban'&&!narrow())body=`<div class="bd-kan">${[['New',g.newq],['Preparing',g.prep],['Ready',g.ready]].map(([t,l])=>`<section class="bd-col"><h2>${t} <span class="bd-cnt">${l.length}</span></h2>${l.map(kanCard).join('')||'<p class="bd-empty">None</p>'}</section>`).join('')}</div>`;
 else body=`<div class="bd-split${S.phoneDetail&&S.sel?' show-detail':''}"><aside class="bd-rail" aria-label="Orders">${rail}</aside><section class="bd-detail" aria-live="polite">${narrow()&&S.sel?'<button type="button" class="btn ghost bd-sm bd-back" id="bd-back">← All orders</button>':''}${detail(find(S.sel))}</section></div>`;
 const keepMin=$('#bd-min')&&document.activeElement===$('#bd-min')?$('#bd-min').value:null,scroll=$('.bd-rail')?$('.bd-rail').scrollTop:0;
 m.innerHTML=bar+warn+modes+body+(S.started?'':`<div class="bd-start" id="bd-start"><div><h2>Order board</h2><p>Tap to start. This turns on the new-order sound${'wakeLock' in navigator?' and keeps the screen awake':''}.</p><button type="button" class="btn bd-big" id="bd-go">Start the board</button><p><label><input type="checkbox" id="bd-startmute"${S.muted?' checked':''}> Start with sound off</label></p></div></div>`);
 if(keepMin!=null&&$('#bd-min')){$('#bd-min').value=keepMin;$('#bd-min').focus()}
 if($('.bd-rail'))$('.bd-rail').scrollTop=scroll;
 S.lastPaint=Date.now()}
let tT=null;function toast(msg,bad){let t=$('#bd-toast');if(!t){t=document.createElement('div');t.id='bd-toast';t.setAttribute('role','status');document.body.appendChild(t)}
 t.className='bd-toast'+(bad?' bad':'');t.textContent=msg;t.hidden=false;clearTimeout(tT);tT=setTimeout(()=>{t.hidden=true},bad?7000:3500)}

// ---------- dialogs ----------
function declineDlg(o){const rs=(S.info&&S.info.reasons)||[];const d=document.createElement('div');d.className='bd-dlgw';d.id='bd-dec';
 d.innerHTML=`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="bd-dect"><h2 id="bd-dect">${o.status==='placed'?'Decline':'Cancel'} ${esc(o.order_number||'')}</h2>
  <p class="muted">The customer sees the reason${o.status==='placed'?'':' (the order is already accepted)'}.</p>
  <div class="bd-rs">${rs.map((r,i)=>`<label class="opt"><input type="radio" name="bd-r" value="${esc(r.k)}"${i===0?' checked':''}> ${esc(r.t)}</label>`).join('')}</div>
  <label>Note to the customer (optional)<input id="bd-note" maxlength="140" placeholder="e.g. Out of pepperoni until tomorrow"></label>
  ${o.payment_status==='paid'?`<p class="notice">This order is paid. After you decline it, refund the customer from the order card in your dashboard${S.info&&S.info.can_refund?'':' (the owner or a sub-admin can refund)'}.</p>`:''}
  <div class="bd-btns"><button class="btn" type="submit" id="bd-decok">${o.status==='placed'?'Decline order':'Cancel order'}</button><button class="btn ghost" type="button" id="bd-decx">Back</button></div></form>`;
 document.body.appendChild(d);const close=()=>d.remove();d.querySelector('#bd-decx').onclick=close;d.addEventListener('keydown',e=>{if(e.key==='Escape')close()});
 d.querySelector('form').onsubmit=e=>{e.preventDefault();const r=(d.querySelector('input[name=bd-r]:checked')||{}).value;if(!r)return;
  enqueue({kind:'decline',oid:o.id,num:o.order_number,reason:r,note:d.querySelector('#bd-note').value.trim()});close()};
 d.querySelector('input[name=bd-r]')&&d.querySelector('input[name=bd-r]').focus()}
function settingsDlg(){const s=(S.info&&S.info.suggest)||{};const d=document.createElement('div');d.className='bd-dlgw';d.id='bd-setd';
 d.innerHTML=`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="bd-sett"><h2 id="bd-sett">Suggested wait</h2>
  <p class="muted">Suggested wait = your shop's usual ready time (${s.base||20} min, set in Storefront) + extra minutes for each ticket already being made, up to a limit.</p>
  <label>Extra minutes per ticket being made<input id="bd-per" type="number" min="0" max="15" value="${s.per_ticket==null?3:s.per_ticket}"></label>
  <label>Most extra minutes in total<input id="bd-cap" type="number" min="0" max="120" value="${s.cap==null?30:s.cap}"></label>
  <div class="bd-btns"><button class="btn" type="submit">Save</button><button class="btn ghost" type="button" id="bd-setx">Close</button></div><p class="notice" id="bd-setmsg" hidden></p></form>`;
 document.body.appendChild(d);const close=()=>d.remove();d.querySelector('#bd-setx').onclick=close;
 d.querySelector('form').onsubmit=async e=>{e.preventDefault();const msg=d.querySelector('#bd-setmsg');
  const r=await S.sb.rpc('vendor_board_settings_save',{p_vendor:S.vid,p:{ticket_minutes:+d.querySelector('#bd-per').value,extra_cap_minutes:+d.querySelector('#bd-cap').value}});
  msg.hidden=false;if(r.error){msg.className='notice err';msg.textContent=r.error.message}else{msg.className='notice ok';msg.textContent='Saved.';await refresh('full')}}}
function etaDlg(o){const cur=o.ready_estimate_at?Math.max(1,mins(new Date(o.ready_estimate_at)-Date.now())):suggest();const d=document.createElement('div');d.className='bd-dlgw';d.id='bd-etad';
 d.innerHTML=`<form class="bd-dlg" role="dialog" aria-modal="true" aria-labelledby="bd-etat"><h2 id="bd-etat">Ready in how many minutes?</h2><p class="muted">${esc(o.order_number||'')} · the customer sees the new time.</p>
  <label>Minutes from now<input id="bd-etam" type="number" min="1" max="600" value="${cur}"></label><div class="bd-btns"><button class="btn" type="submit">Set ready time</button><button class="btn ghost" type="button" id="bd-etax">Back</button></div></form>`;
 document.body.appendChild(d);const close=()=>d.remove();d.querySelector('#bd-etax').onclick=close;
 d.querySelector('form').onsubmit=e=>{e.preventDefault();const m=Math.round(+d.querySelector('#bd-etam').value);if(!(m>=1&&m<=600))return;enqueue({kind:'eta',oid:o.id,num:o.order_number,target:Date.now()+m*60000});close()}}

// ---------- events ----------
function wire(){document.addEventListener('click',e=>{const t=e.target.closest('button,[data-sel]');if(!t||!main().contains(t))return;
 const o=find(S.sel);
 if(t.id==='bd-go'){S.started=true;S.muted=!!($('#bd-startmute')&&$('#bd-startmute').checked);LS.set('cc_board_mute',S.muted);
  try{S.ac=S.ac||new (window.AudioContext||window.webkitAudioContext)();S.ac.resume()}catch(x){}if(S.awake)keepAwake(true);paint();return}
 if(t.dataset.mode){S.mode=t.dataset.mode;LS.set('cc_board_mode',S.mode);paint();window.scrollTo(0,0);return}
 if(t.dataset.tb)return;
 if(t.dataset.sel){S.sel=t.dataset.sel;S.flash.delete(S.sel);S.phoneDetail=true;paint();if(narrow())window.scrollTo(0,0);return}
 if(t.dataset.f){S.filter=t.dataset.f;if(S.filter==='unpaid'){S.mode='orders';if(S.view==='kanban'&&!narrow())S.view='split'}paint();return}
 if(t.id==='bd-back'){S.phoneDetail=false;S.sel=null;paint();return}
 if(t.id==='bd-mute'){S.muted=!S.muted;LS.set('cc_board_mute',S.muted);paint();return}
 if(t.id==='bd-view'){S.view=S.view==='kanban'?'split':'kanban';LS.set('cc_board_view',S.view);paint();return}
 if(t.id==='bd-full'){const el=document.documentElement;if(document.fullscreenElement)document.exitFullscreen();else if(el.requestFullscreen)el.requestFullscreen().catch(()=>{});document.body.classList.toggle('bd-fs');return}
 if(t.id==='bd-print'){if(C.kitchen)C.kitchen.open(S.orders.filter(x=>['placed','confirmed'].includes(x.status)));return}
 if(t.id==='bd-set'){settingsDlg();return}
 if(!o)return;
 if(t.dataset.adj){const i=$('#bd-min');i.value=Math.max(1,Math.min(600,(+i.value||suggest())+(+t.dataset.adj)));S.draft[o.id]=+i.value;upd();return}
 if(t.id==='bd-accept'){const m=Math.round(+$('#bd-min').value);if(!(m>=1&&m<=600)){toast('Enter a wait between 1 and 600 minutes',true);return}enqueue({kind:'accept',oid:o.id,num:o.order_number,minutes:m});return}
 if(t.dataset.add){const base=Math.max(Date.now(),o.ready_estimate_at?new Date(o.ready_estimate_at).getTime():Date.now());const pend=pendingFor(o.id).filter(a=>a.kind==='eta').pop();
  const from=pend?pend.target:base;enqueue({kind:'eta',oid:o.id,num:o.order_number,target:Math.max(Date.now()+60000,from+(+t.dataset.add)*60000)});return}
 if(t.id==='bd-seteta'){etaDlg(o);return}
 if(t.id==='bd-decline'){declineDlg(o);return}
 if(t.dataset.pay){if(o.status!=='cancelled'&&payState(o).k!=='paid')payDlg(o,t.dataset.pay);return}
 if(t.dataset.unpay){undoDlg(o);return}
 if(t.dataset.to){enqueue({kind:'status',oid:o.id,num:o.order_number,to:t.dataset.to});return}});
 document.addEventListener('input',e=>{if(e.target.id==='bd-min')upd()});
 document.addEventListener('change',e=>{if(e.target.id==='bd-shop'){location.href='board.html?v='+encodeURIComponent(e.target.value)}});
 window.addEventListener('online',()=>{if(S.retryRes)S.retryRes();refresh()});
 window.addEventListener('offline',()=>{setConn('offline');paint()});
 document.addEventListener('visibilitychange',()=>{if(document.visibilityState==='visible'){refresh();if(S.started&&S.awake)keepAwake(true)}});
 let w=narrow();window.addEventListener('resize',()=>{if(narrow()!==w){w=narrow();paint()}})}
function upd(){const s=$('#bd-acc-m'),i=$('#bd-min');if(s&&i){s.textContent=Math.round(+i.value)||'?';if(S.sel&&+i.value>0)S.draft[S.sel]=Math.round(+i.value)}}

// ---------- start ----------
async function start(){const m=main();m.classList.add('bd-main');document.body.classList.add('bd-page');
 S.sb=await C.client();if(!S.sb){m.innerHTML='<h1>Order board</h1><div class="notice">Accounts are not switched on in this preview.</div>';return}
 S.user=await C.getUser();if(!S.user){location.href='login.html?next='+encodeURIComponent('board.html'+location.search);return}
 const want=new URLSearchParams(location.search).get('v');
 const acc=await S.sb.rpc('my_vendor_access');
 S.access=(acc.data||[]).filter(a=>a&&(a.perms||[]).includes('orders_view'));
 if(!S.access.length&&acc.error&&missing(acc.error.message)){const v=await S.sb.from('vendors').select('id,name').eq('owner_id',S.user.id).limit(5);S.access=(v.data||[]).map(x=>({vendor_id:x.id,vendor_name:x.name,perms:['orders_view','orders_update']}))}
 const pick=S.access.find(a=>a.vendor_id===want)||(want?null:S.access[0]);
 if(!pick){m.innerHTML='<h1>Order board</h1><div class="notice">You do not have order access for this business. <a href="dashboard-vendor.html">Back to your dashboard</a></div>';return}
 S.vid=pick.vendor_id;
 try{await loadInfo()}catch(e){const food=/Pizzeria and Restaurant/i.test(e.message||'');
  const back='dashboard-vendor.html'+(S.vid?'?v='+encodeURIComponent(S.vid):'')+'#orders';
  m.innerHTML=food?`<h1>Order board</h1><div class="notice">The Order Board is for Pizzeria and Restaurant shops. This shop uses a different storefront template, so its orders stay on the Orders tab.</div><p><a class="btn" href="${back}">Back to orders</a></p>`
   :`<h1>Order board</h1><div class="notice err">${missing(e.message)?'The Order Board needs the v1.32 database update (supabase/order_board_v1_32.sql). Until then use the order cards in your dashboard.':esc(e.message||'Could not open the board')}</div><p><a class="btn" href="${back}">Back to orders</a></p>`;return}
 S.q=LS.get(qkey(),[]).filter(a=>a&&a.oid&&a.kind);
 wire();await refresh();pump();
 if(C.live)C.live.on(n=>{if(!n)return;if(n.kind==='poll_tick'||n.vendor_id===S.vid||n.ref_type==='order')soon()});
 // own polling: quick when realtime is not live (or there are actions waiting), slower otherwise; also repaints the minute counters
 const POLL=window.CC_BOARD_POLL_MS||20000;let last=Date.now();
 S.timer=setInterval(()=>{const live=C.live&&C.live.state==='live';const due=Date.now()-last>=(live&&!S.q.length?(window.CC_BOARD_LIVE_POLL_MS||60000):POLL);
  if(due){last=Date.now();refresh();if(S.q.length&&S.retryRes)S.retryRes()}else if(!document.querySelector('.bd-dlgw')&&document.activeElement&&document.activeElement.id!=='bd-min')paint()},window.CC_BOARD_TICK_MS||15000)}
C.board={_s:S,refresh,suggest,paint};
start().catch(e=>{console.error(e);const m=main();if(m)m.insertAdjacentHTML('beforeend','<div class="notice err">Something went wrong. Please refresh.</div>')});
})();

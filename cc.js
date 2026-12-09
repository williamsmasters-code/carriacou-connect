// Shared: config, Supabase client (lazy, local pinned copy), nav/layout. Loaded on every page before app.js / auth.js.
// v1.31 (M5) clickjacking guard: if this page is inside a frame, hide it at once and try to break out. (The same one-liner sits in every page's <head>;
// real X-Frame-Options / CSP frame-ancestors headers need a proxy such as Cloudflare, which GitHub Pages cannot send.)
if(window.top!==window.self){try{document.documentElement.style.display='none';window.top.location=window.self.location}catch(e){}}
(function(){
const cfg=window.CCONNECT_CONFIG||{};
const configured=/^https:\/\/[a-z0-9-]+\.supabase\.(co|in)\/?$/i.test(cfg.SUPABASE_URL||'')&&!/YOUR-/i.test(cfg.SUPABASE_URL||'')&&(cfg.SUPABASE_ANON_KEY||'').length>20&&!/YOUR-/i.test(cfg.SUPABASE_ANON_KEY||'');
const CDN='vendor/sbclient-2.120.0.umd.js'; // v1.31 (M1): supabase-js pinned to an exact version and served from this site (no third-party script)
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let clientP=null;
// ---- v1.7 live updates: tiny event bus. realtime.js emits notification rows here; pages subscribe with CC.live.on(fn) (returns an unsubscribe function).
const liveFns=new Set();
const live={state:'idle',on(fn){liveFns.add(fn);return ()=>liveFns.delete(fn)},emit(n){[...liveFns].forEach(f=>{try{f(n)}catch(e){console.warn('live handler failed',e)}})}};
// Resolves to a Supabase client, or null when not configured / library failed to load.
function client(){
 if(!configured)return Promise.resolve(null);
 if(clientP)return clientP;
 clientP=new Promise(res=>{
  const make=()=>{try{res(window.supabase.createClient(cfg.SUPABASE_URL,cfg.SUPABASE_ANON_KEY,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}}))}catch(e){console.warn('Supabase init failed',e);res(null)}};
  if(window.supabase)return make();
  const s=document.createElement('script');s.src=CDN;s.onload=make;s.onerror=()=>{console.warn('Could not load supabase-js; using sample mode');res(null)};document.head.appendChild(s);
 });
 return clientP;
}
const TIER_LABEL={lite:'Lite',standard:'Standard',plus:'Plus+',pro:'Pro',enterprise:'Enterprise'};
const TIER_LIMIT={lite:10,standard:25,plus:50,pro:null,enterprise:null};
// ---- plans (v0.9, TEST MODE: no billing). The database (tier_limits table) is the source of truth for limits; this is the display copy. null = unlimited.
const TIERS=[
 {k:'lite',photos:1,name:'Lite',tag:'Start small',staff:0,sub:0,products:10,pos:'Basic',bizAnalytics:false,multi:false,support:false,blurb:'For one person running a small shop or side business.'},
 {k:'standard',photos:1,name:'Standard',tag:'Add a helper',staff:2,sub:0,products:25,pos:'Basic',bizAnalytics:false,multi:false,support:false,blurb:'Owner plus two staff accounts for a growing shop.'},
 {k:'plus',photos:3,name:'Plus+',tag:'Busy counter',staff:5,sub:0,products:50,pos:'Enhanced',bizAnalytics:false,multi:false,support:false,blurb:'Owner plus five staff, with the enhanced point of sale.'},
 {k:'pro',photos:3,name:'Pro',tag:'Run a team',staff:5,sub:2,products:null,pos:'Professional',bizAnalytics:true,multi:false,support:false,blurb:'Two sub-admins, five staff, unlimited products and business analytics.'},
 {k:'enterprise',photos:5,name:'Enterprise',tag:'Island scale',staff:null,sub:null,products:null,pos:'Professional',bizAnalytics:true,multi:true,support:true,blurb:'Variable team size, multiple locations and dedicated support.'}];
const lim=n=>n==null?'Unlimited':String(n);
const ROLE_LABEL={admin:'Owner',subadmin:'Sub-admin',staff:'Staff'};
// what each business role may do (mirrors role_perms() in staff.sql; the database is the real gatekeeper)
const ROLE_PERMS={staff:['orders_view','orders_update','notes','pos','products_view'],subadmin:['orders_view','orders_update','notes','pos','products_view','products_edit','refunds','analytics'],admin:['orders_view','orders_update','notes','pos','products_view','products_edit','refunds','analytics','team','plan','vendor_edit']};
async function getUser(){const sb=await client();if(!sb)return null;try{const {data}=await sb.auth.getSession();return data.session?data.session.user:null}catch(e){return null}}

// ---- orders helpers (v0.4) ----
const SLABEL={placed:'Placed',confirmed:'Confirmed',ready:'Ready',out_for_delivery:'Out for delivery',completed:'Completed',cancelled:'Cancelled'};
const stPill=s=>'<span class="st st-'+esc(s)+'">'+esc(SLABEL[s]||s)+'</span>';
const fdate=d=>{try{return new Date(d).toLocaleString([], {dateStyle:'medium',timeStyle:'short'})}catch(e){return String(d)}};
const fnice=(o)=>o.fulfilment==='delivery'?'Delivery':o.fulfilment==='dine_in'?'Dine-in'+(o.table_name?' · '+o.table_name:''):'Pickup';
const payText=o=>o.fulfilment==='dine_in'?'Table tab (paid at the counter)':o.payment_method==='pay_card_online'?'Paid online by card':o.payment_method==='pay_with_wallet'?'Wallet (retired, old test order)':o.payment_method==='pay_on_delivery'?'Pay on delivery (old order)':'Pay on pickup';
// ---- Connect Pay (v0.6, TEST MODE: play money only) ----
const TESTBANNER='<div class="testbanner" role="note"><b>TEST MODE</b> - play money, not real funds</div>';
const cents=n=>{n=Number(n)||0;const neg=n<0;n=Math.abs(Math.round(n));return (neg?'-':'')+'EC$'+Math.floor(n/100).toLocaleString('en-US')+'.'+String(n%100).padStart(2,'0')};
const toCents=v=>{const m=String(v==null?'':v).trim().replace(/^EC?\$/i,'').replace(/,/g,'').match(/^(\d{1,7})(?:\.(\d{1,2}))?$/);return m?parseInt(m[1],10)*100+parseInt((m[2]||'0').padEnd(2,'0'),10):null};
const uuid=()=>(window.crypto&&crypto.randomUUID)?crypto.randomUUID():'k'+Date.now().toString(36)+Math.random().toString(36).slice(2,12);
const payPill=(o,always)=>!o.payment_status?'':o.payment_method==='pay_card_online'?(o.payment_status==='paid'?'<span class="pp pp-paid">Paid by card'+(Number(o.card_refunded_xcd)>0?' · part refunded':'')+(o.payment_is_test?' (TEST)':'')+'</span>':o.payment_status==='refunded'?'<span class="pp pp-ref">Refunded to card'+(o.payment_is_test?' (TEST)':'')+'</span>':'<span class="pp pp-unpaid">Awaiting card payment</span>'):(o.payment_method&&o.payment_method!=='pay_with_wallet'&&o.payment_status==='unpaid'&&o.offline_status)?(o.offline_status==='paid'?'<span class="pp pp-paid">Paid</span>':o.offline_status==='partial'?'<span class="pp pp-part">Partial · '+cents(Math.round((Number(o.total_xcd)-Number(o.amount_paid_xcd))*100))+' due</span>':always?'<span class="pp pp-unpaid">Unpaid · '+cents(Math.round(Number(o.total_xcd)*100))+' due</span>':''):o.payment_status==='paid'?'<span class="pp pp-paid">Paid (test)</span>':o.payment_status==='refunded'?'<span class="pp pp-ref">Refunded (test)</span>':always?'<span class="pp pp-unpaid">Unpaid</span>':'';
// where may a vendor move an order next? (mirrors the database trigger; the database is the real gatekeeper)
function nextSteps(o){
 const d=o.fulfilment==='delivery';
 return ({placed:[['confirmed','Accept order'],['cancelled','Decline']],confirmed:[['ready',d?'Ready for delivery':'Ready for pickup'],['cancelled','Cancel']],
  ready:[[d?'out_for_delivery':'completed',d?'Out for delivery':'Mark collected'],['cancelled','Cancel']],out_for_delivery:[['completed','Mark delivered'],['cancelled','Cancel']]})[o.status]||[];
}
// v1.32 Order Board: why the shop declined (same wording as _board_reason_label in order_board_v1_32.sql)
const CANCEL_WHY={too_busy:'The shop is too busy right now',sold_out:'An item in your order is sold out',cannot_make:'The shop cannot make this order',customer_request:'Cancelled at your request',other:'Other reason'};
const cancelWhy=o=>o&&o.cancel_reason?(CANCEL_WHY[o.cancel_reason]||'Other reason')+(o.cancel_note?': '+o.cancel_note:''):'';
function timeline(o){
 const hist=(o.order_status_history||[]).slice().sort((a,b)=>new Date(a.changed_at)-new Date(b.changed_at));
 const at={};hist.forEach(h=>{at[h.to_status]=h.changed_at});
 if(!at.placed)at.placed=o.created_at;
 const d=o.fulfilment==='delivery';
 const steps=d?['placed','confirmed','ready','out_for_delivery','completed']:['placed','confirmed','ready','completed'];
 const lab={placed:'Order placed',confirmed:'Confirmed by vendor',ready:d?'Packed and ready':'Ready for pickup',out_for_delivery:'Out for delivery',completed:d?'Delivered':'Collected'};
 const cancelled=o.status==='cancelled';
 const cur=steps.indexOf(o.status);
 let h='<ol class="tl" aria-label="Order progress">';
 steps.forEach((k,i)=>{const done=!!at[k]&&(cancelled||i<=cur);const now=!cancelled&&i===cur;
  h+='<li class="'+(done?'done':'')+(now?' now':'')+'"><b>'+esc(lab[k])+'</b><small>'+(done?esc(fdate(at[k])):'Waiting')+'</small></li>'});
 if(cancelled)h+='<li class="done cancel"><b>Cancelled</b><small>'+esc(fdate(at.cancelled||o.status_updated_at||o.created_at))+'</small>'+(o.cancel_reason?'<small class="tl-why">'+esc(cancelWhy(o))+'</small>':'')+'</li>';
 // v1.22 template shops: estimated ready time (set by the server when the order is placed)
 if(o.ready_estimate_at&&['placed','confirmed'].includes(o.status))h+='<li class="eta"><b>Ready around '+esc(new Date(o.ready_estimate_at).toLocaleString('en-US',{timeZone:'America/Grenada',weekday:'short',hour:'numeric',minute:'2-digit'}))+' AST</b><small>'+(o.status==='confirmed'?'The shop is making your order':'Estimate from the shop')+((m=>m>=1?' · about '+m+' min from now':'')(Math.round((new Date(o.ready_estimate_at)-Date.now())/60000)))+'</small></li>';
 return h+'</ol>';
}

// ---- order notes (v0.5): two-way thread between customer and vendor ----
const NOTE_MAX=1000,NOTE_POLL=20000;
async function noteSummary(sb){const m={};try{const r=await sb.rpc('order_note_summary');((r&&r.data)||[]).forEach(x=>{m[x.oid]=x})}catch(e){}return m}
const newBadge=n=>n>0?'<span class="newnote" title="'+esc(n)+' unread">'+(n>1?esc(n)+' new notes':'New note')+'</span>':'';
// role = 'consumer' | 'vendor' (which side the logged-in person is on). All text is escaped with esc().
function notesWidget(box,o,role,opts){
 opts=opts||{};const sb=opts.sb,user=opts.user,other=role==='vendor'?'consumer':'vendor';
 const RL={vendor:'Vendor',consumer:'Customer'};
 box.innerHTML='<div class="nthread" role="log" aria-live="polite" aria-label="Order notes"><p class="muted">Loading notes…</p></div>'+
  '<form class="nform" autocomplete="off"><label class="sr" for="nt-'+esc(o.id)+'">Write a note</label><textarea id="nt-'+esc(o.id)+'" rows="2" maxlength="'+NOTE_MAX+'" placeholder="'+(role==='vendor'?'Write a note to the customer…':'Write a note to the vendor…')+'"></textarea>'+
  '<div class="nrow"><small class="ncount muted">0 / '+NOTE_MAX+'</small><button class="btn" type="submit" disabled>Send note</button></div><div class="notice err" hidden role="alert"></div></form>';
 const th=box.querySelector('.nthread'),f=box.querySelector('form'),ta=f.querySelector('textarea'),btn=f.querySelector('button'),cnt=f.querySelector('.ncount'),er=f.querySelector('.notice');
 let notes=[],sig='',marked=0,busy=false,timer=null;
 const sync=()=>{const n=ta.value.length;cnt.textContent=n+' / '+NOTE_MAX;cnt.className='ncount '+(n>NOTE_MAX-100?'err-text':'muted');btn.disabled=busy||!ta.value.trim()};
 ta.addEventListener('input',sync);
 ta.addEventListener('keydown',e=>{if(e.key==='Enter'&&(e.ctrlKey||e.metaKey)){e.preventDefault();f.requestSubmit()}});
 const msg=(m)=>{const mine=m.author_role===role;const who=mine?'You':(m.author_name||RL[m.author_role]);
  return '<div class="nmsg '+(mine?'mine':'theirs')+(m.first?' first':'')+'"><div class="nmeta"><b>'+esc(who)+'</b> <span class="nrole r-'+esc(m.author_role)+'">'+esc(RL[m.author_role])+'</span> · '+esc(fdate(m.created_at))+(m.first?' · <i>with the order</i>':'')+'</div><div class="nbody">'+esc(m.body)+'</div></div>'};
 const draw=(stick)=>{const all=(o.notes?[{first:1,author_role:'consumer',author_name:o.contact_name||'',body:o.notes,created_at:o.created_at}]:[]).concat(notes);
  const atEnd=th.scrollHeight-th.scrollTop-th.clientHeight<40;
  th.innerHTML=all.length?all.map(msg).join(''):'<p class="muted nempty">No notes yet. Use this space for questions or updates about this order.</p>';
  if(stick||atEnd)th.scrollTop=th.scrollHeight};
 const fail=e=>{const m=(e&&e.message)||'Could not load notes.';
  return /order_notes|schema cache|does not exist|order_note_summary/i.test(m)?'Notes are not switched on yet (order_notes.sql has not been run in Supabase).':m};
 async function load(){
  if(!box.isConnected){clearInterval(timer);return}
  const r=await sb.from('order_notes').select('*').eq('order_id',o.id).order('created_at',{ascending:true});
  if(r.error){th.innerHTML='<div class="notice err">'+esc(fail(r.error))+'</div>';f.hidden=true;clearInterval(timer);return}
  notes=r.data||[];const s=notes.length+':'+(notes.length?notes[notes.length-1].id:'');
  if(s!==sig){const first=!sig;sig=s;draw(first)}
  const lastOther=notes.filter(n=>n.author_role===other).map(n=>new Date(n.created_at).getTime()).reduce((a,b)=>Math.max(a,b),0);
  if(lastOther>marked&&!document.hidden){marked=lastOther;try{await sb.rpc('mark_order_notes_read',{p_order_id:o.id});if(opts.onRead)opts.onRead(o.id)}catch(e){}}
 }
 f.onsubmit=async e=>{e.preventDefault();const body=ta.value.trim();if(!body||busy)return;
  busy=true;sync();er.hidden=true;
  const r=await sb.from('order_notes').insert({order_id:o.id,author_id:user.id,author_role:role,body}).select();
  busy=false;
  if(r.error){er.textContent=fail(r.error);er.hidden=false;sync();return}
  ta.value='';sync();sig='';await load();th.scrollTop=th.scrollHeight;if(opts.onSent)opts.onSent(o.id)};
  const offLive=live.on(n=>{if(!box.isConnected){offLive();return}if(n&&n.ref_id===o.id&&/^note_/.test(n.kind||''))load()});
 load();
 timer=setInterval(()=>{if(!box.isConnected)return clearInterval(timer);if(!document.hidden)load()},NOTE_POLL);
 return {reload:load,stop:()=>{clearInterval(timer);offLive()}};
}
// only allow same-site relative page names as a post-login destination
function safeNext(){const n=new URLSearchParams(location.search).get('next')||'';return /^[a-z0-9-]+\.html(\?[a-z0-9_=&.-]*)?$/i.test(n)?n:''}
const LOGO='<svg viewBox="0 0 48 48" aria-hidden="true"><defs><linearGradient id="lg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#f4b942"/><stop offset="1" stop-color="#ff6b4a"/></linearGradient></defs><circle cx="24" cy="24" r="23" fill="#0b7285"/><circle cx="33" cy="15" r="6" fill="url(#lg)"/><path d="M24 9 L36 31 H24Z M22 13 L11 31 H22Z" fill="#fff"/><path d="M8 34h32l-4 6H12z" fill="#f4b942"/><path d="M4 41q5-3 10 0t10 0 10 0 10 0" stroke="#9fe3dc" stroke-width="2" fill="none"/></svg>';
const WAVE=(fill,flip)=>'<svg class="wave-sep" viewBox="0 0 1440 90" preserveAspectRatio="none" aria-hidden="true" style="height:clamp(34px,6vw,80px)'+(flip?';transform:scaleY(-1)':'')+'"><path fill="'+fill+'" d="M0 50 C180 100 320 0 540 40 S900 100 1100 40 1340 10 1440 50 V90 H0Z"/></svg>';
function authLinks(){return '<a href="login.html">Sign in</a><a class="pill" href="signup.html">Sign up</a>'}
// v1.7.1 / v1.21: header cart count. When signed in, the server cart (account_carts, via cart_get / cart_set / cart_merge / cart_replace / cart_remove) is the source of truth and follows the account across devices. localStorage cconnect_cart_v1 is the guest cart and a cache. A guest cart is merged into the account on sign-in, then the guest copy is cleared. Logout always clears the local cache so the next person on the device does not see it. Guest carts start empty after logout.
// Count only valid lines: skip empty/'undefined'/'null' keys and non-positive or non-numeric quantities. Stale product ids are removed when a catalogue page (cart, browse, home, etc.) successfully loads products (applied to the server cart too when signed in).
function cartCount(c){let n=0;if(!c||typeof c!=='object'||Array.isArray(c))return 0;for(const[id,q]of Object.entries(c)){if(!id||id==='undefined'||id==='null')continue;const v=Math.floor(Number(q));if(Number.isFinite(v)&&v>0)n+=v}return n}
// v1.23: configured lines (item options / special instructions) live beside the plain cart in cconnect_cart_lines_v1 and count too.
function linesCount(){try{const a=JSON.parse(localStorage.getItem('cconnect_cart_lines_v1'));if(!Array.isArray(a))return 0;return a.reduce((t,l)=>{const v=Math.floor(Number(l&&l.qty));return t+(Number.isFinite(v)&&v>0?Math.min(99,v):0)},0)}catch(e){return 0}}
function cartBadge(){let n=0;try{n=cartCount(JSON.parse(localStorage.getItem('cconnect_cart_v1'))||{})}catch(e){}n+=linesCount();const el=document.getElementById('cartCount');if(el){el.textContent=n;el.setAttribute('aria-label',n+' item'+(n===1?'':'s')+' in cart')}return n}

const CART_KEY='cconnect_cart_v1',CART_OWNER='cconnect_cart_owner',CART_DIRTY='cconnect_cart_dirty',CART_SNAP='cconnect_cart_snap',CART_MERGE='cconnect_cart_merge';
function cartRaw(){try{const c=JSON.parse(localStorage.getItem(CART_KEY));return c&&typeof c==='object'&&!Array.isArray(c)?c:{}}catch(e){return{}}}
function cartClean(c){const out={};if(!c||typeof c!=='object'||Array.isArray(c))return out;for(const[id,q]of Object.entries(c)){const n=Math.floor(Number(q));if(id&&id!=='undefined'&&id!=='null'&&Number.isFinite(n)&&n>0)out[id]=Math.min(99,n)}return out}
function cartWrite(c){try{localStorage.setItem(CART_KEY,JSON.stringify(c||{}))}catch(e){}cartBadge();return c||{}}
function cartAsMap(data){if(!data)return{};if(Array.isArray(data)){const o={};data.forEach(x=>{const id=x&&(x.product_id||x.id),n=Math.floor(Number(x&&(x.qty!=null?x.qty:x.quantity)));if(id&&Number.isFinite(n)&&n>0)o[id]=Math.min(99,n)});return o}if(data.items)return cartAsMap(data.items);return cartClean(data)}
const cart={
 KEY:CART_KEY,
 idOk(id){return !!(id&&id!=='undefined'&&id!=='null')},
 qtyOf(q){const n=Math.floor(Number(q));return Number.isFinite(n)&&n>0?Math.min(99,n):0},
 getLocal(){return cartClean(cartRaw())},
 setLocal(c){return cartWrite(cartClean(c))},
 _owner(){try{return localStorage.getItem(CART_OWNER)||''}catch(e){return ''}},
 _setOwner(id){try{if(id)localStorage.setItem(CART_OWNER,id);else localStorage.removeItem(CART_OWNER)}catch(e){}},
 _dirty(){try{return JSON.parse(localStorage.getItem(CART_DIRTY)||'null')}catch(e){return null}},
 _markDirty(ids){try{if(ids===true){localStorage.setItem(CART_DIRTY,JSON.stringify({all:true}));return}const d=this._dirty()||{};if(d.all)return;(ids||[]).forEach(id=>{if(id)d[id]=1});localStorage.setItem(CART_DIRTY,JSON.stringify(d))}catch(e){}},
 _clearDirty(){try{localStorage.removeItem(CART_DIRTY)}catch(e){}},
 _snap(c){try{localStorage.setItem(CART_SNAP,JSON.stringify(c||{}))}catch(e){}},
 _wantMerge(){try{return localStorage.getItem(CART_MERGE)==='1'}catch(e){return false}},
 _setMerge(on){try{if(on)localStorage.setItem(CART_MERGE,'1');else localStorage.removeItem(CART_MERGE)}catch(e){}},
 _t:null,_flushQ:null,_loginQ:null,
 schedule(){clearTimeout(this._t);this._t=setTimeout(()=>{this.flush()},400)},
 async flush(sb){if(this._flushQ)return this._flushQ;this._flushQ=this._flushDo(sb).finally(()=>{this._flushQ=null});return this._flushQ},
 async _flushDo(sb){
  clearTimeout(this._t);this._t=null;
  const dirty=this._dirty();if(!dirty&&!this._linesDirty())return this.getLocal();
  sb=sb||await client();const u=sb&&await getUser();
  if(!u){this._clearDirty();this._linesDirty(false);return this.getLocal()}
  try{await this._linesFlush(sb)}catch(e){}
  if(!dirty)return this.getLocal();
  const local=this.getLocal();let r=null;
  try{
   if(this._wantMerge()){r=await sb.rpc('cart_merge',{p_cart:local});if(!r||r.error)return local;this._setMerge(false)}
   else if(dirty.all){r=await sb.rpc('cart_replace',{p_cart:local})}
   else{const ids=Object.keys(dirty);if(ids.length>8)r=await sb.rpc('cart_replace',{p_cart:local});
    else{for(const id of ids){r=await sb.rpc('cart_set',{p_product:id,p_qty:local[id]||0});if(!r||r.error)break}}}
  }catch(e){r={error:e}}
  if(!r||r.error)return local;
  this._clearDirty();const next=cartAsMap(r.data);this.setLocal(next);this._snap(next);this._setOwner(u.id);return next;
 },
 async onLogin(sb){if(this._loginQ)return this._loginQ;this._loginQ=this._onLoginDo(sb).finally(()=>{this._loginQ=null});return this._loginQ},
 async _onLoginDo(sb){
  sb=sb||await client();const u=sb&&await getUser();if(!u)return this.getLocal();
  const owner=this._owner();
  if(owner&&owner!==u.id){this.setLocal({});this._setLines([]);this._linesDirty(false);this._clearDirty();this._setOwner('');this._setMerge(false);try{localStorage.removeItem(CART_SNAP)}catch(e){}}
  if(!owner||owner!==u.id){try{await this._linesLogin(sb)}catch(e){}}
  const toMerge=(!owner||owner!==u.id)?this.getLocal():{};
  if(Object.keys(toMerge).length){
   let r;try{r=await sb.rpc('cart_merge',{p_cart:toMerge})}catch(e){r={error:e}}
   if(!r||r.error){this._setOwner(u.id);this._setMerge(true);this._markDirty(true);return this.getLocal()}
   this._setMerge(false);const next=cartAsMap(r.data);this.setLocal(next);this._clearDirty();this._snap(next);this._setOwner(u.id);return next;
  }
  this._setOwner(u.id);return this.sync(sb);
 },
 async onLogout(sb){
  try{clearTimeout(this._t)}catch(e){}
  try{if(sb)await this.flush(sb)}catch(e){}
  this.setLocal({});this._setLines([]);this._linesDirty(false);this._clearDirty();this._setOwner('');this._setMerge(false);
  try{localStorage.removeItem(CART_SNAP)}catch(e){}
  cartBadge();
 },
 async sync(sb,products){
  sb=sb||await client();const u=sb&&await getUser();
  if(!u){return products?this.prune(products,false):this.getLocal()}
  if(this._owner()!==u.id){const c=await this.onLogin(sb);return products?this.prune(products,true):c}
  if(this._wantMerge()||this._dirty())await this.flush(sb);
  let r;try{r=await sb.rpc('cart_get')}catch(e){r={error:e}}
  if(!r||r.error){if(this._dirty()||this._wantMerge());else this._markDirty(true);return products?this.prune(products,false):this.getLocal()}
  this.setLocal(cartAsMap(r.data));this._snap(cartAsMap(r.data));this._setOwner(u.id);
  try{await this._linesSync(sb)}catch(e){}
  return products?this.prune(products,true):this.getLocal();
 },
 prune(products,persist){
  const list=products||[],ok=new Set(list.map(p=>p&&p.id).filter(id=>this.idOk(id)));
  const stock={};list.forEach(p=>{if(p&&this.idOk(p.id)&&p.stock_qty!=null&&Number.isFinite(+p.stock_qty))stock[p.id]=Math.max(0,+p.stock_qty)});
  const raw=this.getLocal(),next={};const dropped=[];
  for(const[id,q]of Object.entries(raw)){
   let n=this.qtyOf(q);if(this.idOk(id)&&n&&ok.has(id)){if(id in stock)n=Math.min(n,stock[id]);if(n)next[id]=n;else dropped.push(id)}else dropped.push(id)
  }
  const same=Object.keys(raw).length===Object.keys(next).length&&Object.keys(next).every(k=>raw[k]===next[k]);
  if(!same){this.setLocal(next);if(persist!==false&&this._owner()){this._markDirty(true);this.schedule()}}
  if(products)this._linesPrune(products);
  cartBadge();return next;
 },
 add(id,q){if(!this.idOk(id))return this.getLocal();const n=this.qtyOf(q);if(!n)return this.getLocal();const c=this.getLocal();c[id]=Math.min(99,(c[id]||0)+n);this.setLocal(c);if(this._owner()){this._markDirty([id]);this.schedule()}return c},
 setQty(id,q){if(!this.idOk(id))return this.getLocal();const c=this.getLocal(),n=this.qtyOf(q);if(!n)delete c[id];else c[id]=n;this.setLocal(c);if(this._owner()){this._markDirty([id]);this.schedule()}return c},
 replace(c){const next=this.setLocal(c);if(this._owner()){this._markDirty(true);this.schedule()}return next},
 // ---- v1.23 configured lines: [{lid, product_id, qty, selections, note, summary, unit, ok, problem}] ----
 // Guest: kept in localStorage only. Signed in: the server (account_carts, line RPCs) is the source of truth; this is its cache.
 // Prices here are only for display. The server prices every line again at checkout.
 LKEY:'cconnect_cart_lines_v1',LDIRTY:'cconnect_cart_lines_dirty',
 lines(){try{const a=JSON.parse(localStorage.getItem(this.LKEY));return Array.isArray(a)?a.filter(l=>l&&this.idOk(l.product_id)&&this.qtyOf(l.qty)).map(l=>Object.assign({},l,{qty:this.qtyOf(l.qty)})):[]}catch(e){return[]}},
 _setLines(a){try{localStorage.setItem(this.LKEY,JSON.stringify((a||[]).slice(0,50)))}catch(e){}cartBadge();return this.lines()},
 _linesDirty(on){try{if(on===undefined)return localStorage.getItem(this.LDIRTY)==='1';if(on)localStorage.setItem(this.LDIRTY,'1');else localStorage.removeItem(this.LDIRTY)}catch(e){}return false},
 _lkey(pid,sel,note,wt,ln){return pid+'|'+JSON.stringify((sel||[]).map(x=>[x.option_id,x.placement||'whole']))+'|'+String(note||'').trim()+'|w'+(wt||'')+'|L'+(ln||'')},
 _fromServer(data){return (Array.isArray(data)?data:[]).filter(x=>x&&x.configured).map(x=>({lid:x.line_id,product_id:x.product_id,qty:x.qty,selections:x.selections||null,note:x.note||'',summary:x.summary||'',unit:x.unit_price_xcd!=null?Number(x.unit_price_xcd):null,regular:x.regular_unit_price_xcd!=null?Number(x.regular_unit_price_xcd):(x.regular!=null?Number(x.regular):null),ok:x.ok!==false,problem:x.problem||'',name:x.name||'',weight:x.weight!=null?Number(x.weight):null,weight_unit:x.weight_unit||null,estimated:!!x.estimated,length:x.length!=null?Number(x.length):null,sell_unit:x.sell_unit||null}))},
 _payload(a){return (a||this.lines()).map(l=>Object.assign({product_id:l.product_id,qty:l.qty,selections:l.selections||null,note:l.note||null},l.weight?{weight:l.weight}:{},l.length?{length:l.length}:{}))},
 async addLine(l){
  const q=this.qtyOf(l.qty||1);if(!this.idOk(l.product_id)||!q)return {error:{message:'Choose a quantity'}};
  if(this._owner()){const sb=await client(),u=sb&&await getUser();
   if(u){let r;try{r=l.length?await sb.rpc('cart_add_building_line',{p_product:l.product_id,p_qty:q,p_length:l.length,p_note:l.note||null}):l.weight?await sb.rpc('cart_add_weight_line',{p_product:l.product_id,p_weight:l.weight,p_note:l.note||null}):await sb.rpc('cart_add_line',{p_product:l.product_id,p_qty:q,p_selections:l.selections||null,p_note:l.note||null})}catch(e){r={error:e}}
    if(r&&!r.error){this._setLines(this._fromServer(r.data));return {data:this.lines()}}
    if(r&&r.error&&!/Could not find the function|schema cache|Failed to fetch|NetworkError/i.test(r.error.message||''))return {error:r.error}}}
  const a=this.lines(),k=this._lkey(l.product_id,l.selections,l.note,l.weight,l.length),hit=a.find(x=>this._lkey(x.product_id,x.selections,x.note,x.weight,x.length)===k);
  if(hit){if(l.weight){hit.qty=1;hit.weight=l.weight;if(l.unit!=null)hit.unit=Number(l.unit);if(l.regular!=null)hit.regular=Number(l.regular);if(l.summary)hit.summary=l.summary}else if(l.length){hit.qty=Math.min(99,hit.qty+q);hit.length=l.length;if(l.unit!=null)hit.unit=Number(l.unit);if(l.regular!=null)hit.regular=Number(l.regular);if(l.summary)hit.summary=l.summary}else hit.qty=Math.min(99,hit.qty+q)}else a.push({lid:'local-'+uuid(),product_id:l.product_id,qty:l.weight?1:q,selections:l.selections||null,note:l.note||'',summary:l.summary||'',unit:l.unit!=null?Number(l.unit):null,regular:l.regular!=null?Number(l.regular):null,ok:true,problem:'',name:l.name||'',weight:l.weight||null,length:l.length||null});
  this._setLines(a);if(this._owner()){this._linesDirty(true);this.schedule()}return {data:this.lines()}},
 async updateLine(lid,q,sel,note,meta){
  const a=this.lines(),i=a.findIndex(x=>x.lid===lid);if(i<0)return {error:{message:'That cart line is no longer there'}};
  const reconf=sel!==undefined;q=Math.max(0,Math.min(99,Math.floor(Number(q))||0));
  if(this._owner()&&!String(lid).startsWith('local-')){const sb=await client(),u=sb&&await getUser();
   if(u){let r;try{r=await sb.rpc('cart_update_line',{p_line:lid,p_qty:q,p_selections:reconf?(sel||null):null,p_note:reconf?(note||null):null,p_reconfigure:reconf})}catch(e){r={error:e}}
    if(r&&!r.error){this._setLines(this._fromServer(r.data));return {data:this.lines()}}
    if(r&&r.error&&!/Could not find the function|schema cache|Failed to fetch|NetworkError/i.test(r.error.message||''))return {error:r.error}}}
  if(!q)a.splice(i,1);else{a[i].qty=q;if(reconf){a[i].selections=sel||null;a[i].note=note||'';if(meta){a[i].summary=meta.summary||'';a[i].unit=meta.unit!=null?Number(meta.unit):null;a[i].regular=meta.regular!=null?Number(meta.regular):null}a[i].ok=true;a[i].problem=''}}
  this._setLines(a);if(this._owner()){this._linesDirty(true);this.schedule()}return {data:this.lines()}},
 async removeLines(lids){
  lids=(lids||[]).filter(Boolean);if(!lids.length)return this.lines();
  this._setLines(this.lines().filter(x=>!lids.includes(x.lid)));
  const srv=lids.filter(x=>!String(x).startsWith('local-'));
  if(this._owner()&&srv.length){const sb=await client(),u=sb&&await getUser();
   if(u){let r;try{r=await sb.rpc('cart_remove_lines',{p_lines:srv})}catch(e){r={error:e}}
    if(r&&!r.error)this._setLines(this._fromServer(r.data));else{this._linesDirty(true);this.schedule()}}}
  return this.lines()},
 async _linesFlush(sb){if(!this._linesDirty())return;let r;try{r=await sb.rpc('cart_replace_lines',{p_lines:this._payload()})}catch(e){r={error:e}}if(r&&!r.error){this._linesDirty(false);this._setLines(this._fromServer(r.data))}},
 async _linesLogin(sb){const a=this.lines();let r;
  try{r=a.length?await sb.rpc('cart_merge_lines',{p_lines:this._payload(a)}):await sb.rpc('cart_lines')}catch(e){r={error:e}}
  if(r&&!r.error){this._linesDirty(false);this._setLines(this._fromServer(r.data))}else if(a.length)this._linesDirty(true)},
 async _linesSync(sb){if(this._linesDirty())await this._linesFlush(sb);if(this._linesDirty())return;let r;try{r=await sb.rpc('cart_lines')}catch(e){r={error:e}}if(r&&!r.error)this._setLines(this._fromServer(r.data))},
 _linesPrune(products){const ok=new Set((products||[]).map(p=>p&&p.id));const a=this.lines(),b=a.filter(l=>ok.has(l.product_id));if(b.length!==a.length){this._setLines(b);if(this._owner()){this._linesDirty(true);this.schedule()}}return b},
 async removeMany(ids){
  const c=this.getLocal();(ids||[]).forEach(id=>delete c[id]);this.setLocal(c);
  const sb=await client(),u=sb&&await getUser();
  if(u&&ids&&ids.length){
   let r;try{r=await sb.rpc('cart_remove',{p_ids:ids})}catch(e){r={error:e}}
   if(!r||r.error){try{for(const id of ids){const s=await sb.rpc('cart_set',{p_product:id,p_qty:0});if(s.error)throw s.error}this._clearDirty()}catch(e){this._markDirty(ids);return this.getLocal()}}
   else{const next=cartAsMap(r.data);this.setLocal(next);this._snap(next)}
  }
  cartBadge();return this.getLocal();
 }
};
document.addEventListener('visibilitychange',()=>{if(document.visibilityState==='hidden')cart.flush()});
window.addEventListener('pagehide',()=>{cart.flush()});

// v1.8: role identity. body.role-* drives accent colours; header chip names the role; dashboards get a role hero.
const ROLEUI={guest:{t:'Guest',i:'👋'},customer:{t:'Customer',i:'🛍️'},vendor:{t:'Vendor',i:'🏪'},staff:{t:'Vendor team',i:'🧑‍🍳'},admin:{t:'Admin',i:'🛡️'}};
const HERO={consumer:{k:'Customer space',t:'My dashboard',s:'Your orders, receipts and wallet in one place.',i:'🛍️'},vendordash:{k:'Vendor studio',t:'Vendor dashboard',s:'Run your shop: products, orders, analytics and team.',i:'🏪'},admin:{k:'Platform control',t:'Platform admin',s:'Plans, vendors, customers and platform settings.',i:'🛡️'}};
// v1.24.1: sf = link to the Storefront tab (owners and sub-admins only). The vendor badge (role chip) then becomes a link to it.
function setRole(r,shop,sf){const b=document.body;b.className=b.className.replace(/\brole-\w+/g,'').trim();b.classList.add('role-'+r);
 let c=document.getElementById('roleChip');
 if(c&&!!sf!==(c.tagName==='A')){const n=document.createElement(sf?'a':'span');n.id='roleChip';c.replaceWith(n);c=n}
 if(c&&sf){c.href=sf;c.setAttribute('aria-label','Open your Storefront'+(shop?' ('+shop+')':''))}else if(c)c.removeAttribute('aria-label');
 if(c){const u=ROLEUI[r]||ROLEUI.guest;c.className='rolechip rc-'+r;c.innerHTML='<i aria-hidden="true">'+u.i+'</i>'+esc(u.t)+(shop?'<small>'+esc(shop)+'</small>':'');c.title='Signed in as '+u.t+(shop?' · '+shop:'')+(sf?' · open your Storefront':'')}
 const h=document.getElementById('roleHero');if(h&&shop&&b.dataset.page==='vendordash'){const s=h.querySelector('.rh-shop');if(s)s.textContent=shop}}
function roleHero(){const pg=document.body.dataset.page,H=HERO[pg];if(!H)return;const h1=document.querySelector('main>h1');if(!h1)return;
 h1.insertAdjacentHTML('beforebegin','<section class="rolehero rh-'+pg+'" id="roleHero"><div class="rh-ic" aria-hidden="true">'+H.i+'</div><div><span class="rh-k">'+H.k+'</span><h1>'+H.t+'</h1><p>'+H.s+' <b class="rh-shop"></b></p>'+(pg==='consumer'?'<a class="rh-sell" href="apply.html">Have something to sell? Become a vendor →</a>':'')+'</div></section>');h1.remove()}
// v1.10: phone menu. Up to 900px the role links live in a sheet opened by the Menu button; Marketplace, Cart and bell stay in the bar.
function navMenu(){const b=document.getElementById('navBtn'),m=document.getElementById('navMore'),sc=document.getElementById('navScrim');if(!b||!m)return;
 if(sc)document.body.appendChild(sc);
 const set=o=>{document.body.classList.toggle('navopen',o);b.setAttribute('aria-expanded',o?'true':'false');if(sc)sc.hidden=!o;if(o){const h=document.querySelector('header');if(h)m.style.top=Math.max(8,h.getBoundingClientRect().bottom+8)+'px';const f=m.querySelector('a');if(f)f.focus()}};
 b.onclick=()=>set(!document.body.classList.contains('navopen'));if(sc)sc.onclick=()=>set(false);
 m.addEventListener('click',e=>{if(e.target.closest('a'))set(false)});
 document.addEventListener('keydown',e=>{if(e.key==='Escape'&&document.body.classList.contains('navopen')){set(false);b.focus()}});
 matchMedia('(min-width:901px)').addEventListener('change',e=>{if(e.matches)set(false)})}
// v1.11: in-page payment confirmation. confirmPay({title,rows:[[label,value]],amountCents,vat:'Includes VAT 15%: EC$6.52',balanceCents,confirmText,onConfirm})
// Resolves true after onConfirm succeeded (dialog shows "Paying…" and stays locked meanwhile), false on cancel. onConfirm may return an error string to show and stay open.
let payDlgOpen=false;
function confirmPay(o){if(payDlgOpen)return Promise.resolve(false);payDlgOpen=true;
 return new Promise(res=>{const prev=document.activeElement;const after=o.balanceCents==null?null:Number(o.balanceCents)-Number(o.amountCents);
  const w=document.createElement('div');w.className='paydlg-wrap';w.innerHTML=`<div class="paydlg" role="dialog" aria-modal="true" aria-labelledby="pdT" aria-describedby="pdD">
   <div class="pd-top"><span class="pd-ic" aria-hidden="true">${esc(o.icon||'💳')}</span><div><span class="pd-k">${esc(o.kicker||'Confirm payment · TEST MODE')}</span><h2 id="pdT">${esc(o.title||'Confirm payment')}</h2></div></div>
   <div id="pdD">${o.amountCents==null?'':`<div class="pd-amt"><span>${esc(o.amountLabel||'You pay')}</span><b>${cents(o.amountCents)}</b>${o.vat?`<small>${esc(o.vat)}</small>`:''}</div>`}${o.bodyHtml||''}
   <dl class="pd-rows">${(o.rows||[]).map(([k,v])=>`<div><dt>${esc(k)}</dt><dd>${esc(v)}</dd></div>`).join('')}
   ${o.balanceCents!=null?`<div><dt>Wallet balance now</dt><dd>${cents(o.balanceCents)}</dd></div><div class="pd-after${after<0?' neg':''}"><dt>Balance after payment</dt><dd>${cents(after)}</dd></div>`:''}</dl>
   <p class="pd-note">${esc(o.note==null?'Play money only. No real funds move.':o.note)}</p><p class="pd-err" role="alert" hidden></p></div>
   <div class="pd-btns"><button type="button" class="btn ghost" data-pd="no">Cancel</button><button type="button" class="btn" data-pd="yes"${after!=null&&after<0?' disabled':''}>${esc(o.confirmText||'Confirm pay')}</button></div></div>`;
  document.body.appendChild(w);document.body.classList.add('pd-open');
  const yes=w.querySelector('[data-pd=yes]'),no=w.querySelector('[data-pd=no]'),er=w.querySelector('.pd-err');let busy=false;
  const close=v=>{if(busy&&!v)return;document.removeEventListener('keydown',key,true);w.remove();document.body.classList.remove('pd-open');payDlgOpen=false;try{prev&&prev.focus()}catch(e){}res(v)};
  const key=e=>{if(e.key==='Escape'){e.preventDefault();close(false)}else if(e.key==='Tab'){const f=[...w.querySelectorAll('button:not([disabled]),input,select,textarea')];if(!f.length){e.preventDefault();return}const i=f.indexOf(document.activeElement);if(e.shiftKey&&i<=0){e.preventDefault();f[f.length-1].focus()}else if(!e.shiftKey&&i===f.length-1){e.preventDefault();f[0].focus()}else if(i<0){e.preventDefault();f[0].focus()}}};
  document.addEventListener('keydown',key,true);
  w.addEventListener('mousedown',e=>{if(e.target===w&&!busy)close(false)});no.onclick=()=>close(false);
  yes.onclick=async()=>{if(busy)return;busy=true;yes.disabled=true;no.disabled=true;const t=yes.textContent;yes.textContent=o.busyText||'Paying…';er.hidden=true;
   let r;try{r=o.onConfirm?await o.onConfirm(w):null}catch(e){r=(e&&e.message)||'The payment did not go through.'}
   busy=false;if(r){er.textContent=r;er.hidden=false;yes.textContent=t;yes.disabled=false;no.disabled=false;yes.focus();return}close(true)};
  (w.querySelector('[data-pd-focus]')||(yes.disabled?no:yes)).focus()})}
// v1.20: card payment wording follows config.js PAYMENTS_MODE: mock = test mode, live = no note, unset/off = coming soon
const cardNote=()=>{const m=(window.CCONNECT_CONFIG||{}).PAYMENTS_MODE||'off';return m==='mock'?'(in TEST MODE for now: test cards only, no real money)':m==='live'?'':'(coming soon)'};
function layout(){
 document.querySelectorAll('[data-cc-cardnote]').forEach(e=>e.textContent=cardNote());
 const live=configured;
 const out=live?authLinks():'<a href="login.html">Sign in</a>';
 const msg=live?('Preview v1.36.1 – products labeled SAMPLE are fictional. '+((window.CCONNECT_CONFIG||{}).PAYMENTS_MODE==='mock'?'Pay on pickup, or by card in TEST MODE (no real money). ':'Pay on pickup only for now (card payments coming soon). ')+'Delivery coming soon. CC Cash and plans are TEST MODE. No real billing.'):'Preview v1.1 – all vendors and products are SAMPLE data. Accounts are not switched on yet. No real payments.';
 if(!document.querySelector('link[data-cc-fonts]')){const l=document.createElement('link');l.rel='stylesheet';l.dataset.ccFonts='1';l.href='https://fonts.googleapis.com/css2?family=Fraunces:ital,opsz,wght@0,9..144,600;0,9..144,800;1,9..144,600&family=Plus+Jakarta+Sans:wght@400;500;700;800&display=swap';document.head.appendChild(l)}
 const m=document.querySelector('main');if(m)m.id='main';
 const home=document.body.dataset.page==='home';
 document.body.insertAdjacentHTML('afterbegin','<a class="skip" href="#main">Skip to content</a><div class="banner">'+msg+'</div><header><div class="row"><a class="logo" href="index.html">'+LOGO+'<div>Carriacou <span>Connect</span><small class="slogan">Shop the island, Online</small></div></a><span id="roleChip" class="rolechip rc-guest">Guest</span><nav aria-label="Main"><a class="mktbtn'+(/browse\.html$/.test(location.pathname)||document.body.dataset.page==='browse'?' on" aria-current="page':'')+'" href="browse.html"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 9l1.5-5h15L21 9M3 9h18M3 9v1a3 3 0 006 0 3 3 0 006 0 3 3 0 006 0V9M5 13v7h14v-7"/></svg>Marketplace</a><a class="cartlink" href="cart.html">Cart<b id="cartCount">0</b></a><span id="bellWrap"></span><button type="button" class="navbtn" id="navBtn" aria-expanded="false" aria-controls="navMore"><span class="nb-bars" aria-hidden="true"><i></i><i></i><i></i></span><span class="nb-t">Menu</span></button><div id="navMore" class="navmore"><span id="roleNav"><a href="tiers.html">Plans</a><a href="apply.html">Sell</a></span><span id="authNav">'+out+'</span></div></nav><div class="navscrim" id="navScrim" hidden></div></div></header>');
 navMenu();roleHero();setRole('guest');cartBadge();if(!window.CC_CART_WIRED){window.CC_CART_WIRED=1;addEventListener('storage',e=>{if(!e.key||e.key==='cconnect_cart_v1'||e.key==='cconnect_cart_lines_v1')cartBadge()});addEventListener('pageshow',cartBadge)}
 const hasBand=document.querySelector('.band');
 document.body.insertAdjacentHTML('beforeend',(hasBand?'':WAVE('#04202c',false).replace('class="wave-sep"','class="wave-sep foot-wave"'))+'<footer><b>Carriacou Connect®</b><br>by Williams’ Tech · Marketplace v1.36.1 preview<br><a href="apply.html">Sell on Carriacou Connect</a> · <a href="vendor-terms.html">Vendor terms (draft)</a><br>Sea, reef, spice and sail: made on Carriacou.</footer>');
 if(live)authNav();
 if(!matchMedia('(prefers-reduced-motion: reduce)').matches&&'IntersectionObserver' in window){const io=new IntersectionObserver(es=>es.forEach(e=>{if(e.isIntersecting){e.target.classList.add('in');io.unobserve(e.target)}}),{threshold:.08});window.CC_REVEAL=()=>document.querySelectorAll('.rv:not(.in)').forEach(x=>io.observe(x))}
 else window.CC_REVEAL=()=>document.querySelectorAll('.rv').forEach(x=>x.classList.add('in'));
}
async function acctStatus(sb){ // the person's OWN suspension status (admin_customers.sql). Quietly "not suspended" if the function is not installed.
 try{const r=await sb.rpc('my_account_status');return r&&!r.error&&r.data&&r.data.suspended?{suspended:true,message:r.data.message||'Your account is suspended. Please contact Carriacou Connect support.'}:{suspended:false}}catch(e){return {suspended:false}}
}
async function suspBanner(sb){
 if(document.getElementById('suspBanner'))return;
 const st=await acctStatus(sb);window.CC.suspended=!!st.suspended;if(!st.suspended)return;
 const h=document.querySelector('header');if(!h||document.getElementById('suspBanner'))return;
 h.insertAdjacentHTML('afterend','<div class="notice err susp-banner" id="suspBanner" role="alert"><b>Account suspended.</b> '+esc(st.message)+'</div>');
}
// load realtime.js once per page after login and start it (bell, toasts, live refresh)
function startLive(sb,user){
 const go=()=>{if(window.CC.rt)window.CC.rt.start(sb,user)};
 if(window.CC.rt)return go();
 if(document.querySelector('script[data-cc-rt]'))return;
 const s=document.createElement('script');s.src='realtime.js';s.dataset.ccRt='1';s.onload=go;s.onerror=()=>console.warn('realtime.js did not load; live updates are off');document.head.appendChild(s);
 if(!startLive.susp){startLive.susp=1;live.on(n=>{if(n&&/^account_(suspended|reactivated)$/.test(n.kind||'')){const b=document.getElementById('suspBanner');if(b)b.remove();suspBanner(sb)}})}
}
// v1.16 feature flags (wallet_repurpose.sql). Before that file runs, the RPC is missing and the old behaviour stays (legacy: parked wallet in test mode).
let _fl=null;
async function flags(){if(_fl)return _fl;const D={legacy:true,wallet_mode:'off',delivery_enabled:false,card_payments_enabled:false,rewards_enabled:false,vendor_credit_enabled:false,gift_cards_enabled:false,fee_card_pct:1,fee_direct_pct:2};
 try{const sb=await client();if(!sb)return (_fl=D);const r=await sb.rpc('platform_flags_get');_fl=(r&&!r.error&&r.data)?Object.assign({legacy:false,delivery_enabled:false,card_payments_enabled:false},r.data):D}catch(e){_fl=D}return _fl}
const POINTS_NOTE='CC Points are rewards, not money. You earn them only on orders placed on Carriacou Connect: paid online by card, or pay-on-pickup orders once the shop marks them collected. They cannot be bought, transferred, cashed out or used to pay shops.';
// v1.8.1: role-specific nav. Last role cached (cc_role_v1) and painted at once to avoid a Guest flash, then verified.
const RKEY='cc_role_v1';
const DASH={customer:['dashboard-consumer.html','My orders'],vendor:['dashboard-vendor.html','Vendor studio'],staff:['dashboard-vendor.html','Team studio'],admin:['admin.html','Admin']};
// v1.24.1: sf (optional) = the Storefront link for shop owners and sub-admins: a Storefront item in the nav and on the vendor badge.
const SF_TAB='dashboard-vendor.html#storefront';
function paintNav(r,shop,sf){const el=document.getElementById('authNav'),rn=document.getElementById('roleNav');if(!el)return;
 if(r!=='vendor'&&r!=='staff')sf='';
 document.body.classList.toggle('has-sf',!!sf);
 setRole(r,shop,sf);
 if(r==='guest'){const bw=document.getElementById('bellWrap');if(bw)bw.innerHTML='';if(rn)rn.innerHTML='<a href="tiers.html">Plans</a><a href="apply.html">Sell</a>';el.innerHTML=authLinks();return}
 if(rn)rn.innerHTML=r==='vendor'?'<a href="tiers.html">Plans</a>':'';
 const d=DASH[r],here=location.pathname.split('/').pop()===d[0];
 const bw=document.getElementById('bellWrap');if(bw&&!document.getElementById('ccBell'))bw.innerHTML='<span id="ccBell" class="bellslot"></span>';
 const sfHere=!!sf&&here&&location.hash==='#storefront';
 el.innerHTML='<a class="dashlink'+(here&&!sfHere?' on':'')+'" href="'+d[0]+'">'+d[1]+'</a>'+(sf?'<a class="sflink'+(sfHere?' on':'')+'" id="sfNavLink" href="'+esc(sf)+'">Storefront</a>':'')+(r==='admin'||r==='staff'?'<a href="dashboard-consumer.html">My orders</a>':'')+(r==='vendor'?'<a href="funds.html">CC Cash</a>':'<a href="rewards.html">Rewards</a>'+(r==='admin'||r==='staff'?'':'<a href="store.html">Points Store</a>'))+'<a href="account.html">Account</a><a class="pill" href="#" id="logoutLink">Log out</a>'}
document.addEventListener('click',async e=>{const a=e.target.closest&&e.target.closest('#logoutLink');if(!a)return;e.preventDefault();try{localStorage.removeItem(RKEY)}catch(x){}const sb=await client();try{if(window.CC&&window.CC.cart)await window.CC.cart.onLogout(sb)}catch(x){}if(sb)await sb.auth.signOut();location.href='index.html'});
async function authNav(){
 let cached=null;try{cached=JSON.parse(localStorage.getItem(RKEY))}catch(e){}
 if(cached&&DASH[cached.r])paintNav(cached.r,cached.shop||'',cached.sf||'');
 const sb=await client();if(!sb)return;
 const render=async user=>{
  if(!user){try{localStorage.removeItem(RKEY)}catch(e){}try{if(cart._owner())await cart.onLogout(sb)}catch(e){}paintNav('guest');return}
  let role='consumer',team=false,sf='';try{const {data}=await sb.from('profiles').select('role').eq('id',user.id).maybeSingle();if(data)role=data.role}catch(e){}
  if(role!=='vendor'&&role!=='admin'){try{const r=await sb.rpc('my_vendor_access');team=!r.error&&Array.isArray(r.data)&&r.data.length>0;
   // v1.24.1: a sub-admin gets the Storefront link to the first business where they are an active sub-admin (staff cannot open the Storefront tab)
   const a=team?r.data.find(x=>x&&x.status==='active'&&(x.role==='subadmin'||x.role==='admin')):null;if(a)sf='dashboard-vendor.html?v='+encodeURIComponent(a.vendor_id)+'#storefront'}catch(e){}}
  suspBanner(sb);
  let shop='';if(role==='vendor'){try{const v=await sb.from('vendors').select('name,status').eq('owner_id',user.id).limit(1);if(v.data&&v.data[0]){shop=v.data[0].name;if(!v.data[0].status||['approved','suspended','shutdown'].includes(v.data[0].status))sf=SF_TAB}}catch(e){}}
  const r=role==='admin'?'admin':role==='vendor'?'vendor':team?'staff':'customer';
  if(!cached||cached.uid!==user.id||cached.r!==r||(cached.shop||'')!==shop||(cached.sf||'')!==sf||!document.getElementById('ccBell'))paintNav(r,shop,sf);
  try{localStorage.setItem(RKEY,JSON.stringify({uid:user.id,r,shop,sf}))}catch(e){}
  try{await cart.sync(sb)}catch(e){}
  startLive(sb,user)};
 render(await getUser());
 sb.auth.onAuthStateChange((ev)=>{if(ev==='SIGNED_OUT')render(null)});
}
const PCOLS='id,vendor_id,name,description,price_xcd,category,image_url,active,featured,created_at,updated_at,stock_qty,low_stock_threshold,sku',PCOLS_BASE='id,vendor_id,name,description,price_xcd,category,image_url,active,featured,created_at,updated_at,stock_qty,low_stock_threshold'; // never '*': products.cost_price is private (standard_analytics.sql)
// Price breakdown of one order row (v1.5): [{k,v,kind}]. kind: 'neg' (discount), 'info' (tax already inside the total), 'total'.
// Old orders (before tax_delivery.sql) have no tax_xcd: no tax line is shown for them.
function xcdAmt(n){return 'EC$'+Number(n||0).toFixed(2)}
function youSavedText(save,regular){if(!(Number(save)>0))return '';return 'You saved '+xcdAmt(save)+(Number(regular)>0?' (regular '+xcdAmt(regular)+')':'')}
function lineRegular(l){const u=Number(l&&l.unit);return l&&l.regular!=null&&l.regular!==''?Number(l.regular):u}
function cartMerchandise(lines){let sub=0,reg=0;(lines||[]).forEach(l=>{const q=Number(l.qty)||1,u=Number(l.unit)||0,r=lineRegular(l);if(Number.isFinite(u))sub+=u*q;if(Number.isFinite(r))reg+=r*q});return {subtotal:Math.round(sub*100)/100,regular:Math.round(reg*100)/100,savings:Math.round(Math.max(0,reg-sub)*100)/100}}
function orderLines(o){
 const L=[{k:'Subtotal',v:Number(o.subtotal_xcd)||0}];
 const save=Number(o.savings_xcd)||0,reg=Number(o.regular_subtotal_xcd)||0;
 if(save>0)L.push({k:youSavedText(save,reg),v:save,kind:'save',regular:reg});
 if(Number(o.discount_xcd)>0)L.push({k:o.discount_source==='deal'?'Deal'+(o.discount_label?': '+o.discount_label:''):'Promo discount'+(o.discount_source==='code'&&o.discount_label?' ('+o.discount_label+')':''),v:-Number(o.discount_xcd),kind:'neg'});
 if(o.fulfilment==='delivery'||Number(o.delivery_fee_xcd)>0)L.push({k:'Delivery fee'+(o.delivery_area?' ('+o.delivery_area+')':''),v:Number(o.delivery_fee_xcd)||0});
 if(o.tax_xcd!=null&&Number(o.tax_rate_pct)>0)L.push({k:(o.tax_inclusive?'Includes VAT':'VAT')+' ('+Number(o.tax_rate_pct)+'%)',v:Number(o.tax_xcd)||0,kind:o.tax_inclusive?'info':''});
 L.push({k:'Total',v:Number(o.total_xcd)||0,kind:'total'});return L}
// v1.19 installable app (PWA). Registers the versioned service worker (sw.js) and offers "Add to Home Screen":
//  - Android / desktop Chrome or Edge: uses the beforeinstallprompt event (the button appears only when the browser allows install)
//  - iOS Safari: a short sheet with the steps (Share, then Add to Home Screen)
//  - hidden when already installed (display-mode standalone) or dismissed (remembered for 30 days in localStorage cc_a2hs_dismissed)
//  Places: a header button, the menu, and a small banner on the home page.
(function(){
 const KEY='cc_a2hs_dismissed',DAYS=30;
 const sa=()=>matchMedia('(display-mode: standalone)').matches||navigator.standalone===true;
 if('serviceWorker' in navigator&&/^https?:$/.test(location.protocol))window.addEventListener('load',()=>navigator.serviceWorker.register('sw.js').catch(()=>{}));
 const dismissed=()=>{const t=+localStorage.getItem(KEY)||0;return t&&Date.now()-t<DAYS*864e5};
 const ua=navigator.userAgent;
 const ios=(/iphone|ipad|ipod/i.test(ua)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1))&&/safari/i.test(ua)&&!/crios|fxios|edgios/i.test(ua);
 let ev=null;
 const removeAll=()=>document.querySelectorAll('[data-a2hs]').forEach(x=>x.remove());
 const dismiss=()=>{try{localStorage.setItem(KEY,String(Date.now()))}catch(e){}removeAll()};
 function sheet(){if(document.querySelector('.a2hs-sheet'))return;if(document.body.classList.contains('navopen')){const nb=document.getElementById('navBtn');if(nb)nb.click()}
  const back=document.createElement('div');back.className='a2hs-back';back.dataset.a2hs='1';
  back.innerHTML='<div class="a2hs-sheet" role="dialog" aria-modal="true" aria-labelledby="a2hs-t"><h2 id="a2hs-t">Add Carriacou Connect to your Home Screen</h2><ol><li>Tap the <b>Share</b> button <span class="a2hs-ico" aria-hidden="true">⬆︎</span> in Safari\u2019s toolbar.</li><li>Scroll and tap <b>Add to Home Screen</b> <span class="a2hs-ico" aria-hidden="true">＋</span>.</li><li>Tap <b>Add</b>. The app opens from your Home Screen like any other app.</li></ol><div class="a2hs-btns"><button type="button" class="btn" data-ok>Got it</button><button type="button" class="btn ghost" data-no>Don\u2019t show again</button></div></div>';
  document.body.appendChild(back);const close=()=>back.remove();
  back.addEventListener('click',e=>{if(e.target===back)close()});back.querySelector('[data-ok]').onclick=close;back.querySelector('[data-no]').onclick=()=>{close();dismiss()};
  back.addEventListener('keydown',e=>{if(e.key==='Escape')close()});back.querySelector('[data-ok]').focus()}
 async function install(){if(ios){sheet();return}if(ev){const e=ev;ev=null;e.prompt();let r=null;try{r=await e.userChoice}catch(x){}if(r&&r.outcome==='accepted')removeAll();else if(r&&r.outcome==='dismissed')dismiss();return}if(ios)sheet()}
 function add(){if(sa()||dismissed()||(!ev&&!ios))return;
  const hdr=document.querySelector('header nav');if(hdr&&!document.getElementById('a2hsHead')){const b=document.createElement('button');b.type='button';b.id='a2hsHead';b.className='a2hs-head';b.dataset.a2hs='1';b.setAttribute('aria-label','Install the app: add Carriacou Connect to your home screen');b.innerHTML='<span aria-hidden="true">📲</span><span class="a2hs-lbl">Install app</span>';b.onclick=install;const nb=document.getElementById('navBtn');hdr.insertBefore(b,nb||null)}
  const m=document.querySelector('.navmore');if(m&&!document.getElementById('a2hs')){m.insertAdjacentHTML('beforeend','<button type="button" id="a2hs" class="a2hs" data-a2hs="1"><span aria-hidden="true">📲</span> Add to Home Screen</button>');document.getElementById('a2hs').onclick=install}
  if(document.body.dataset.page==='home'&&!document.getElementById('a2hsBan')){const h=document.querySelector('.hero-wrap')||document.querySelector('main');if(h){const d=document.createElement('div');d.id='a2hsBan';d.className='a2hs-ban';d.dataset.a2hs='1';d.setAttribute('role','region');d.setAttribute('aria-label','Install the app');
   d.innerHTML='<span class="a2hs-banic" aria-hidden="true">📲</span><span class="a2hs-bantx"><b>Get the app</b> Add Carriacou Connect to your Home Screen. Free, no app store needed.</span><button type="button" class="btn" data-go>Add to Home Screen</button><button type="button" class="a2hs-x" data-x aria-label="Dismiss for 30 days">✕</button>';
   h.after(d);d.querySelector('[data-go]').onclick=install;d.querySelector('[data-x]').onclick=dismiss}}}
 const ready=f=>document.readyState==='loading'?document.addEventListener('DOMContentLoaded',f):f();
 window.addEventListener('beforeinstallprompt',e=>{e.preventDefault();ev=e;ready(()=>setTimeout(add,0))});
 window.addEventListener('appinstalled',removeAll);
 if(ios)ready(()=>setTimeout(add,0));
 window.CC_A2HS={add,sheet,dismiss,install,KEY};
})();

// v1.36.1 Pizza sections always read Size, Crust, Cheese, Sauce, Toppings, then any other section in its stored order.
// The stored order comes from the shop's option-group positions (live "Custom Pizza": Cheese, Crust, Sauce, Size, Toppings), so the
// pages sort by this fixed rank on the device; nothing stored is changed. Only used where pizza sections are shown (Pizzeria items).
const PZ_RANK=[[/^(pizza )?sizes?$|^tama(ñ|n)os?$/i,0],[/crust|dough|masa|corteza/i,1],[/cheese|queso/i,2],[/sauce|salsa/i,3],[/topping|cobertura/i,4]];
function pzRank(name){const n=String(name||'').trim();for(const [re,r] of PZ_RANK)if(re.test(n))return r;return 5}
const pzStable=(arr,nameOf)=>arr.map((x,i)=>[x,i]).sort((a,b)=>pzRank(nameOf(a[0]))-pzRank(nameOf(b[0]))||a[1]-b[1]).map(x=>x[0]);
// option groups of a product (product_options): the size group first, then by name rank
function pzSortGroups(groups){if(!Array.isArray(groups))return groups;return groups.map((g,i)=>[g,i]).sort((a,b)=>(a[0].is_size?0:Math.max(1,pzRank(a[0].name)))-(b[0].is_size?0:Math.max(1,pzRank(b[0].name)))||a[1]-b[1]).map(x=>x[0])}
// saved choices of an order line (selections[]): entries of one group stay together and keep their order
function pzSortSel(sel){if(!Array.isArray(sel))return sel;const order=[],by=new Map();
 sel.forEach(s=>{const k=s&&s.group_id!=null?s.group_id:(s&&s.group)||'';if(!by.has(k)){by.set(k,[]);order.push(k)}by.get(k).push(s)});
 return pzStable(order,k=>((by.get(k)[0]||{}).group)).flatMap(k=>by.get(k))}
// a saved summary "Cheese: Cheddar · Crust: Classic · ...": reorder the " · " parts by their "Group:" label (parts without a label keep their place at the end)
function pzSortSummary(str){if(typeof str!=='string'||str.indexOf(' · ')<0)return str;const parts=str.split(' · ');
 if(!parts.some(p=>/^[^:]{1,60}: /.test(p)))return str;
 return pzStable(parts,p=>{const m=/^([^:]{1,60}): /.exec(p);return m?m[1]:''}).join(' · ')}

// v1.23: the chosen options and special instructions of one order line (order_items.options_summary / line_note), for receipts and vendor views
function optLine(it){if(!it)return '';const s=pzSortSummary(it.options_summary||it.summary||''),n=it.line_note||it.note||'';return (s?'<span class="oi-opts">'+String(s).split(' · ').map(esc).join('<br>')+'</span>':'')+(n?'<span class="oi-note">Note: '+esc(n)+'</span>':'')}

// v1.32.1: shared "Open Order Board" entry points (dashboard, studio, storefront editor, owner public bar).
// Same gating as the Orders-tab button: a live Pizzeria or Restaurant storefront.
const BOARD_TPL=['pizzeria','restaurant'];
const boardIsTpl=k=>BOARD_TPL.includes(k);
const boardHref=id=>'board.html?v='+encodeURIComponent(id);
const boardCount=n=>Number(n)>0?(' · '+Number(n)+' new'):'';
const boardCard=(id,n,where)=>`<aside class="ob-entry" id="ob-${where}" aria-label="Order board"><div class="ob-copy"><b>Order board</b><span class="muted">Accept incoming orders, set a wait, and mark them ready</span></div><a class="btn" id="ob-open-${where}" href="${boardHref(id)}">Open Order Board${boardCount(n)}</a></aside>`;
const boardEntry={TPL:BOARD_TPL,isTpl:boardIsTpl,href:boardHref,
  cardHtml:(id,n)=>boardCard(id,n,'dash'),
  studioHtml:(id,n)=>boardCard(id,n,'studio'),
  sfmHtml:(id,n)=>`<a class="btn sm" id="ob-open-sfm" href="${boardHref(id)}">Open Order Board${boardCount(n)}</a>`,
  publicHtml:id=>`<a class="btn sm" id="ob-open-public" href="${boardHref(id)}">Open Order Board</a>`};

window.CC={pzSortGroups,pzSortSel,pzSortSummary,pzRank,cancelWhy,boardEntry,optLine,linesCount,cardNote,flags,POINTS_NOTE,confirmPay,setRole,cart,cartCount,cartBadge,live,orderLines,youSavedText,cartMerchandise,acctStatus,PCOLS,PCOLS_BASE,TESTBANNER,cents,toCents,uuid,payPill,noteSummary,newBadge,notesWidget,NOTE_POLL,SLABEL,stPill,fdate,fnice,payText,nextSteps,timeline,safeNext,WAVE,configured,client,esc,getUser,layout,TIER_LABEL,TIER_LIMIT,TIERS,lim,ROLE_LABEL,ROLE_PERMS,
 xcd:n=>'EC$'+Number(n).toFixed(2)};
layout();
})();
// v1.16c: phone "stacked card" tables. Copies each column header into data-l on its cells (CSS shows it as a label).
(function(){
 const label=t=>{const hr=t.querySelector('thead tr')||t.querySelector('tr');if(!hr)return;const hs=[...hr.children].map(h=>h.textContent.trim());
  t.querySelectorAll('tr').forEach(tr=>{if(tr===hr)return;let i=0;[...tr.children].forEach(td=>{if(td.tagName==='TD'&&!td.hasAttribute('data-l'))td.setAttribute('data-l',td.colSpan>1?'':(hs[i]||''));i+=td.colSpan||1})})};
 const scan=()=>document.querySelectorAll('table.stack').forEach(label);
 const start=()=>{scan();new MutationObserver(()=>scan()).observe(document.body,{childList:true,subtree:true})};
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);else start();
 if(window.CC)window.CC.stackTables=scan;
})();

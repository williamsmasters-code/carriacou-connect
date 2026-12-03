// v1.31 Admin Panel "Security alerts" tab. HIGH alerts raised by the database (a shop hit the order limit of 10 orders in 10 minutes) and MEDIUM store notices
// (an owner shut their store down: the admin can reactivate it or close it for good from here; the history is always kept).
// One open alert per shop with a counter; the admin reads it and acknowledges it. A bell notification points here (admin.html#security).
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const TZ='America/Grenada';
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'})+' AST':'';
const SEV={high:'HIGH',critical:'CRITICAL',medium:'MEDIUM',low:'LOW'};
const KIND={order_throttle:'Order limit reached',store_shutdown:'Store shut down'};
async function mount(el,sb){
 let view='open',list=[],msg=null,openAck=null,openAct=null;
 const load=async()=>{const r=await sb.rpc('admin_security_alerts',{p_status:view});
  if(r.error){el.innerHTML='<h2>Security alerts and store notices</h2><div class="notice err" role="alert">'+(/Could not find the function|schema cache/.test(r.error.message||'')?'Security alerts are not switched on yet: run supabase/security_v1_31.sql in Supabase.':esc(r.error.message||'Could not load.'))+'</div>';return false}
  list=r.data||[];return true};
 const head=a=>`<span class="sec-sev sev-${esc(a.severity)}">${esc(SEV[a.severity]||a.severity)}</span> <b>${esc(KIND[a.kind]||a.kind)}</b> · ${esc(a.vendor_name||'Shop')}${a.vendor_number?' <span class="muted">('+esc(a.vendor_number)+')</span>':''}`;
 const body=a=>{const d=a.details||{};
  if(a.kind==='store_shutdown')return `<p>Shut down by its owner${d.owner_name?' <b>'+esc(d.owner_name)+'</b>':''}${d.owner_email?' <span class="muted">('+esc(d.owner_email)+')</span>':''}. ${d.reason?'Reason: <b>“'+esc(d.reason)+'”</b>. ':'No reason given. '}Open orders now: <b>${esc(a.open_orders_now==null?d.open_orders:a.open_orders_now)}</b> (they can still be finished). The shop is hidden and takes no new orders.</p>
   <p class="muted">Shut down ${esc(dt(a.first_seen))}${a.blocked_count>1?' · '+esc(a.blocked_count)+' times':''} · status now: <b>${esc(a.vendor_status||'unknown')}</b></p>`;
  return `<p><b>${esc(a.blocked_count)}</b> order${a.blocked_count===1?'':'s'} blocked${a.customers?' · '+esc(a.customers)+' customer'+(a.customers===1?'':'s'):''} · limit ${esc(d.max_orders||10)} orders per ${esc(d.window_minutes||10)} minutes for the whole shop</p>
   <p class="muted">First blocked ${esc(dt(a.first_seen))} · latest ${esc(dt(a.last_seen))}</p>`};
 const acts=a=>{if(a.kind!=='store_shutdown'||!['shutdown','suspended','rejected'].includes(a.vendor_status))return '';
  const mine=openAct&&openAct.id===a.id?openAct.type:null;
  const btns=`<p class="sec-acts">${a.vendor_status==='shutdown'?`<button type="button" class="btn" data-act="reactivate" data-id="${esc(a.id)}">Reactivate store…</button> `:''}<button type="button" class="btn danger" data-act="close" data-id="${esc(a.id)}">Close for good…</button></p>`;
  if(mine==='reactivate')return `<form class="atq-f sec-actf" data-do="reactivate" data-vendor="${esc(a.vendor_id)}"><label>Why are you reopening it? <small>(3 to 300 characters)</small><input name="reason" maxlength="300" required placeholder="e.g. Owner asked to reopen"></label><p><button class="btn" type="submit">Reactivate</button> <button type="button" class="btn ghost" data-cancel="1">Cancel</button></p></form>`;
  if(mine==='close')return `<form class="atq-f sec-actf" data-do="close" data-vendor="${esc(a.vendor_id)}" data-name="${esc(a.vendor_name||'')}"><div class="notice err" role="alert"><b>Close ${esc(a.vendor_name||'this business')} for good?</b> The shop disappears for everyone and cannot be reopened from the app. Nothing is deleted: products, orders, wallet and logs are kept, a permanent archive record is written, and the business number ${esc(a.vendor_number||'')} is never used again. Not allowed while orders are still open.</div><label>Type the business name to confirm<input name="confirm" autocomplete="off" required placeholder="${esc(a.vendor_name||'')}"></label><label>Reason <small>(3 to 300 characters)</small><input name="reason" maxlength="300" required></label><p><button class="btn danger" type="submit">Close for good</button> <button type="button" class="btn ghost" data-cancel="1">Cancel</button></p></form>`;
  return btns};
 const card=a=>{const open=a.status==='open';
  return `<li class="atq sec-alert ${open?'sec-open':'sec-done'} sec-k-${esc(a.kind)}" id="sec-${esc(a.id)}"><div class="atq-h">${head(a)}</div>${body(a)}
  ${open?(openAck===a.id?`<form class="atq-f" data-ack="${esc(a.id)}"><label>Note (optional)<input name="note" maxlength="300" placeholder="e.g. test traffic, or the shop was running a sale"></label><p><button class="btn" type="submit">Acknowledge</button> <button type="button" class="btn ghost" data-cancel="1">Cancel</button></p></form>`
     :`<p><button type="button" class="btn ghost" data-open-ack="${esc(a.id)}">Acknowledge…</button></p>`)+acts(a)
   :`<p class="muted">Acknowledged ${esc(dt(a.ack_at))}${a.ack_by_name?' by '+esc(a.ack_by_name):''}${a.ack_note?' · “'+esc(a.ack_note)+'”':''}</p>`}</li>`};
 const draw=()=>{
  el.innerHTML=`<h2>Security alerts and store notices</h2>
  <p class="muted">The database raises a HIGH alert when something looks wrong. Today: a shop got more than 10 orders in 10 minutes (all customers together), so extra orders were refused with a friendly message. Repeats of the same problem raise the counter on the open alert instead of making new ones. MEDIUM notices tell you a store owner shut their store down: you can reactivate it or close it for good (the history is always kept).</p>
  ${msg?`<div class="notice ${msg.ok?'':'err'}" role="${msg.ok?'status':'alert'}">${esc(msg.t)}</div>`:''}
  <div class="dtabs sec-views" role="tablist"><button type="button" data-v="open" class="${view==='open'?'on':''}">Open</button><button type="button" data-v="acknowledged" class="${view==='acknowledged'?'on':''}">Acknowledged</button><button type="button" data-v="all" class="${view==='all'?'on':''}">All</button></div>
  ${list.length?'<ul class="atq-list">'+list.map(card).join('')+'</ul>':'<p class="notice">'+(view==='open'?'No open security alerts.':'Nothing here.')+'</p>'}`;
  el.querySelectorAll('[data-v]').forEach(b=>b.onclick=async()=>{view=b.dataset.v;msg=null;openAck=null;if(await load())draw()});
  el.querySelectorAll('[data-open-ack]').forEach(b=>b.onclick=()=>{openAck=b.dataset.openAck;openAct=null;draw()});
  el.querySelectorAll('[data-act]').forEach(b=>b.onclick=()=>{openAct={id:b.dataset.id,type:b.dataset.act};openAck=null;draw()});
  el.querySelectorAll('[data-cancel]').forEach(b=>b.onclick=()=>{openAck=null;openAct=null;draw()});
  el.querySelectorAll('form[data-do]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();const btn=f.querySelector('button[type=submit]');const kind=f.dataset.do,reason=f.reason.value.trim();
   if(reason.length<3){msg={t:'Please give a reason (at least 3 characters).',ok:false};draw();return}
   if(kind==='close'&&f.confirm.value.trim().toLowerCase()!==(f.dataset.name||'').trim().toLowerCase()){msg={t:'Type the exact business name to confirm.',ok:false};draw();return}
   btn.disabled=true;const r=kind==='close'?await sb.rpc('admin_vendor_delete',{p_vendor:f.dataset.vendor,p_confirm:f.confirm.value.trim(),p_reason:reason}):await sb.rpc('admin_vendor_reactivate',{p_vendor:f.dataset.vendor,p_reason:reason});
   if(r.error){msg={t:r.error.message||'That did not work.',ok:false};btn.disabled=false;draw();return}
   msg={t:kind==='close'?'Business closed for good. Its history and number are kept in the archive.':'Store reactivated. It is open to shoppers again.',ok:true};openAct=null;if(await load())draw();
   const b=document.querySelector('#admtabs [data-t=security] .nbadge');if(b){const n=Math.max(0,(+b.textContent||1)-1);if(n)b.textContent=n;else b.remove()}});
  el.querySelectorAll('form[data-ack]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();const btn=f.querySelector('button[type=submit]');btn.disabled=true;
   const r=await sb.rpc('admin_security_alert_ack',{p_id:f.dataset.ack,p_note:f.note.value.trim()||null});
   if(r.error){msg={t:r.error.message||'Could not acknowledge.',ok:false};btn.disabled=false;draw();return}
   msg={t:'Alert acknowledged. If the problem happens again a new alert is raised.',ok:true};openAck=null;if(await load())draw();
   const b=document.querySelector('#admtabs [data-t=security] .nbadge');if(b){const n=Math.max(0,(+b.textContent||1)-1);if(n)b.textContent=n;else b.remove()}});
 };
 if(await load())draw();
}
C.adminSecurity={mount};
})();

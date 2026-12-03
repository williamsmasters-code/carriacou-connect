// v1.31 Admin Panel "Security alerts" tab. HIGH alerts raised by the database (today: a shop hit the order limit of 10 orders in 10 minutes).
// One open alert per shop with a counter; the admin reads it and acknowledges it. A bell notification points here (admin.html#security).
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const TZ='America/Grenada';
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'})+' AST':'';
const SEV={high:'HIGH',critical:'CRITICAL',medium:'MEDIUM',low:'LOW'};
const KIND={order_throttle:'Order limit reached'};
async function mount(el,sb){
 let view='open',list=[],msg=null,openAck=null;
 const load=async()=>{const r=await sb.rpc('admin_security_alerts',{p_status:view});
  if(r.error){el.innerHTML='<h2>Security alerts</h2><div class="notice err" role="alert">'+(/Could not find the function|schema cache/.test(r.error.message||'')?'Security alerts are not switched on yet: run supabase/security_v1_31.sql in Supabase.':esc(r.error.message||'Could not load.'))+'</div>';return false}
  list=r.data||[];return true};
 const card=a=>{const open=a.status==='open';
  return `<li class="atq sec-alert ${open?'sec-open':'sec-done'}" id="sec-${esc(a.id)}"><div class="atq-h"><span class="sec-sev sev-${esc(a.severity)}">${esc(SEV[a.severity]||a.severity)}</span> <b>${esc(KIND[a.kind]||a.kind)}</b> · ${esc(a.vendor_name||'Shop')}${a.vendor_number?' <span class="muted">('+esc(a.vendor_number)+')</span>':''}</div>
  <p><b>${esc(a.blocked_count)}</b> order${a.blocked_count===1?'':'s'} blocked${a.customers?' · '+esc(a.customers)+' customer'+(a.customers===1?'':'s'):''} · limit ${esc((a.details||{}).max_orders||10)} orders per ${esc((a.details||{}).window_minutes||10)} minutes for the whole shop</p>
  <p class="muted">First blocked ${esc(dt(a.first_seen))} · latest ${esc(dt(a.last_seen))}</p>
  ${open?(openAck===a.id?`<form class="atq-f" data-ack="${esc(a.id)}"><label>Note (optional)<input name="note" maxlength="300" placeholder="e.g. test traffic, or the shop was running a sale"></label><p><button class="btn" type="submit">Acknowledge</button> <button type="button" class="btn ghost" data-cancel="1">Cancel</button></p></form>`
     :`<p><button type="button" class="btn" data-open-ack="${esc(a.id)}">Acknowledge…</button></p>`)
   :`<p class="muted">Acknowledged ${esc(dt(a.ack_at))}${a.ack_by_name?' by '+esc(a.ack_by_name):''}${a.ack_note?' · “'+esc(a.ack_note)+'”':''}</p>`}</li>`};
 const draw=()=>{
  el.innerHTML=`<h2>Security alerts</h2>
  <p class="muted">The database raises a HIGH alert when something looks wrong. Today: a shop got more than 10 orders in 10 minutes (all customers together), so extra orders were refused with a friendly message. Repeats of the same problem raise the counter on the open alert instead of making new ones.</p>
  ${msg?`<div class="notice ${msg.ok?'':'err'}" role="${msg.ok?'status':'alert'}">${esc(msg.t)}</div>`:''}
  <div class="dtabs sec-views" role="tablist"><button type="button" data-v="open" class="${view==='open'?'on':''}">Open</button><button type="button" data-v="acknowledged" class="${view==='acknowledged'?'on':''}">Acknowledged</button><button type="button" data-v="all" class="${view==='all'?'on':''}">All</button></div>
  ${list.length?'<ul class="atq-list">'+list.map(card).join('')+'</ul>':'<p class="notice">'+(view==='open'?'No open security alerts.':'Nothing here.')+'</p>'}`;
  el.querySelectorAll('[data-v]').forEach(b=>b.onclick=async()=>{view=b.dataset.v;msg=null;openAck=null;if(await load())draw()});
  el.querySelectorAll('[data-open-ack]').forEach(b=>b.onclick=()=>{openAck=b.dataset.openAck;draw()});
  el.querySelectorAll('[data-cancel]').forEach(b=>b.onclick=()=>{openAck=null;draw()});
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

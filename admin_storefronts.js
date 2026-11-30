// v1.25 Admin Panel: storefront requests (Multi_Storefront_Plan v2, Phases B and C). Shown under the Template requests tab.
// Queue: approve (optional note; waive the fee with a reason) or deny (reason required). Approved but unpaid: mark an office payment.
// Fee settings: one-off setup fee per extra storefront and the template copy fee. Every action is checked and audited in supabase/storefronts.sql.
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const TZ='America/Grenada';
const money=c=>c==null?'not set':'EC$'+(Number(c)/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'})+' AST':'';
const TL={lite:'Lite',standard:'Standard',plus:'Plus+',pro:'Pro',enterprise:'Enterprise'};
const toC=v=>{v=String(v||'').replace(/[,\s]/g,'').replace(/^EC\$/i,'');if(v==='')return null;const n=Number(v);return isFinite(n)&&n>=0?Math.round(n*100):NaN};
const fixErr=m=>String(m||'Something went wrong.').replace(/^(STOREFRONT_LIMIT|STOREFRONT):\s*/,'');
const qTxt=q=>!q?'':!q.eligible?'<span class="err-text">over the plan limit ('+esc(TL[q.tier]||q.tier)+')</span>':q.included?'EC$0 (Enterprise)':!q.fee_set?'<span class="err-text">fee not set</span>':
 money(q.total_cents)+' = setup '+money(q.setup_fee_cents)+(q.template_kind==='copy'?' + template copy '+money(q.template_fee_cents):q.template_kind==='template'?' + template '+money(q.template_fee_cents):'')+(q.pro_discount_pct>0?' (Pro −'+(+q.pro_discount_pct)+'% on the template part)':'');
async function mount(el,sb){
 let D=null,msg=null,open=null;
 const say=(t,ok)=>{msg={t,ok}};
 const load=async()=>{const r=await sb.rpc('admin_storefront_requests',{p_status:null});
  if(r.error){el.innerHTML=/Could not find the function|schema cache/.test(r.error.message||'')?'':'<h2>Storefront requests</h2><div class="notice err">'+esc(r.error.message)+'</div>';return false}
  D=r.data;return true};
 const loc=r=>[r.location_name,r.address].filter(Boolean).map(esc).join(', ');
 const pendHtml=r=>`<li class="atq" id="asq-${esc(r.id)}"><div class="atq-h"><b>${esc(r.vendor_name)}</b> <span class="badge">${esc(TL[r.tier]||r.tier)}</span> wants storefront <b>${esc(r.name)}</b> <span class="muted">(${r.used} of ${r.max} used · ${esc(dt(r.created_at))})</span></div>
  <p class="muted">${esc(r.template_label)} · vendor.html?s=${esc(r.slug)}${loc(r)?' · '+loc(r):''}</p>
  <p class="muted">Quoted ${r.quote&&r.quote.fee_set?money(r.quote.total_cents):r.quote&&r.quote.included?'EC$0':'not set'} · would bill now: ${qTxt(r.quote_now)}</p>
  ${r.request_note?`<p>“${esc(r.request_note)}”</p>`:''}
  ${open===r.id+':a'?`<form class="atq-f" data-saf="${esc(r.id)}"><label>Note to the shop (optional)<input name="note" maxlength="300"></label><label class="chk"><input type="checkbox" name="waive"> <span>Waive the fee</span></label><label>Reason for waiving<input name="wr" maxlength="300" placeholder="e.g. Launch partner"></label><p><button class="btn" type="submit">Approve</button> <button type="button" class="btn ghost" data-sx>Back</button></p></form>`
   :open===r.id+':d'?`<form class="atq-f" data-sdf="${esc(r.id)}"><label>Reason for denying (the shop sees this)<textarea name="reason" rows="2" maxlength="300" required></textarea></label><p><button class="btn" type="submit">Deny</button> <button type="button" class="btn ghost" data-sx>Back</button></p></form>`
   :`<p><button type="button" class="btn" data-sa="${esc(r.id)}">Approve…</button> <button type="button" class="btn ghost" data-sd="${esc(r.id)}">Deny…</button></p>`}</li>`;
 const payHtml=r=>{const b=r.bill||{};
  return `<li class="atq"><div class="atq-h"><b>${esc(r.vendor_name)}</b> · ${esc(r.name)} · <b>${money(b.invoice_cents)}</b> invoiced${b.from_funds_cents>0?' ('+money(b.from_funds_cents)+' already from CC Cash)':''}</div><p class="muted">Approved ${esc(dt(r.decided_at))}. Cancelled automatically after 30 days if unpaid.</p>
  ${open===r.id+':p'?`<form class="atq-f" data-spf="${esc(r.id)}"><label>Receipt or note<input name="note" maxlength="200" placeholder="e.g. Cash receipt 101"></label><p><button class="btn" type="submit">Mark paid</button> <button type="button" class="btn ghost" data-sx>Back</button></p></form>`:`<p><button type="button" class="btn ghost" data-sp="${esc(r.id)}">Paid at the office…</button></p>`}</li>`};
 const SL={live:'Open',paused:'Paused',denied:'Denied',cancelled:'Cancelled',awaiting_payment:'Waiting for payment'};
 const draw=()=>{const rq=D.requests||[],pend=rq.filter(r=>r.status==='pending'),pay=rq.filter(r=>r.status==='awaiting_payment'),hist=rq.filter(r=>!['pending','awaiting_payment'].includes(r.status)).slice(0,30),F=D.fees||{},L=D.limits||{};
  el.innerHTML=`<h2>Storefront requests</h2>${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
  <p class="muted">Pro shops can have up to ${L.pro||3} storefronts and Enterprise up to ${L.enterprise||20} (Lite, Standard and Plus+: 1). Each extra storefront has a one-off setup fee, plus the template fee for a template the shop does not have yet, or the cheaper copy fee for one it already has. The Pro discount applies to the template part. Enterprise: no fees.</p>
  <h3>Waiting for a decision (${pend.length})</h3>${pend.length?`<ul class="atq-list">${pend.map(pendHtml).join('')}</ul>`:'<p class="muted">No storefront requests waiting.</p>'}
  <h3>Approved, waiting for payment (${pay.length})</h3>${pay.length?`<ul class="atq-list">${pay.map(payHtml).join('')}</ul>`:'<p class="muted">None.</p>'}
  <h3>Storefront fees</h3><form id="asf" class="atf" novalidate>
   <label>Setup fee per extra storefront (EC$)<input name="setup" inputmode="decimal" value="${F.setup_fee_cents==null?'':(F.setup_fee_cents/100).toFixed(2)}" placeholder="not set"></label>
   <label>Template copy fee (EC$)<input name="copy" inputmode="decimal" value="${F.copy_fee_cents==null?'':(F.copy_fee_cents/100).toFixed(2)}" placeholder="not set"></label>
   <p class="muted"><small>The copy fee is charged when a new storefront uses a template the shop already has. Leave a fee blank for “not set”: those requests can only be approved with Waive fee. Changing fees does not change requests already approved.</small></p>
   <p><button class="btn" type="submit">Save storefront fees</button></p></form>
  <h3>Recent storefront decisions</h3>${hist.length?`<ul class="atq-hist">${hist.map(r=>`<li><b>${esc(r.vendor_name)}</b> · ${esc(r.name)} · ${esc(SL[r.status]||r.status)} · ${esc(dt(r.decided_at||r.updated_at))}${r.deny_reason?' · “'+esc(r.deny_reason)+'”':''}${r.cancel_reason?' · '+esc(r.cancel_reason):''}</li>`).join('')}</ul>`:'<p class="muted">None yet.</p>'}`;
  msg=null;wire()};
 const act=async(fn,okText)=>{const r=await fn();if(r.error)say(fixErr(r.error.message),false);else{say(okText,true);open=null}await load();draw()};
 const wire=()=>{
  el.querySelectorAll('[data-sa]').forEach(b=>b.onclick=()=>{open=b.dataset.sa+':a';draw()});
  el.querySelectorAll('[data-sd]').forEach(b=>b.onclick=()=>{open=b.dataset.sd+':d';draw();const t=el.querySelector('[data-sdf] textarea');t&&t.focus()});
  el.querySelectorAll('[data-sp]').forEach(b=>b.onclick=()=>{open=b.dataset.sp+':p';draw()});
  el.querySelectorAll('[data-sx]').forEach(b=>b.onclick=()=>{open=null;draw()});
  el.querySelectorAll('[data-saf]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();const w=f.waive.checked,wr=f.wr.value.trim();
   if(w&&wr.length<3){say('Give a reason for waiving the fee.',false);return draw()}
   await act(()=>sb.rpc('admin_storefront_approve',{p_storefront:f.dataset.saf,p_note:f.note.value.trim()||null,p_waive:w,p_waive_reason:w?wr:null}),'Approved.')});
  el.querySelectorAll('[data-sdf]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();const rs=f.reason.value.trim();if(rs.length<3){say('Give the shop a reason for denying the request.',false);return draw()}
   await act(()=>sb.rpc('admin_storefront_deny',{p_storefront:f.dataset.sdf,p_reason:rs}),'Denied. The shop sees your reason.')});
  el.querySelectorAll('[data-spf]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();await act(()=>sb.rpc('admin_storefront_mark_paid',{p_storefront:f.dataset.spf,p_note:f.note.value.trim()||null}),'Marked paid. The storefront is open.')});
  const ff=el.querySelector('#asf');if(ff)ff.onsubmit=async e=>{e.preventDefault();const s=toC(ff.setup.value),c=toC(ff.copy.value);
   if(Number.isNaN(s)||Number.isNaN(c)){say('Check the fees (numbers only, e.g. 150 or 150.00).',false);return draw()}
   await act(()=>sb.rpc('admin_set_storefront_fees',{p_setup_fee_cents:s,p_copy_fee_cents:c}),'Storefront fees saved.')};
 };
 el.innerHTML='<p class="muted">Loading storefront requests…</p>';
 if(await load())draw();
}
C.adminStorefronts={mount};
// the Template requests tab shows template requests, then storefront requests
if(C.adminTemplates&&!C.adminTemplates._sf){const m0=C.adminTemplates.mount;
 C.adminTemplates={_sf:true,mount:async(el,sb)=>{el.innerHTML='<div id="atpl-mount"></div><div id="asf-mount" class="asf-wrap"></div>';await m0(el.querySelector('#atpl-mount'),sb);await mount(el.querySelector('#asf-mount'),sb)}}}
})();

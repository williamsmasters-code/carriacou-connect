// v1.22 Admin Panel "Template requests" tab (Storefront templates, Phase 1).
// Queue: approve (optional note; waive the fee with a reason) or deny (reason required, the shop sees it).
// Approved but unpaid: mark an office payment. Fee settings: setup fee per template, Pro discount %, change fee.
// Shops with templates: switch a template off, or restore the shop's own template. Every action is checked and audited in SQL.
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const TZ='America/Grenada';
const money=c=>c==null?'not set':'EC$'+(Number(c)/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
const dt=d=>d?new Date(d).toLocaleString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric',hour:'numeric',minute:'2-digit'})+' AST':'';
const dOnly=d=>d?new Date(d).toLocaleDateString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric'}):'';
const TL={lite:'Lite',standard:'Standard',plus:'Plus+',pro:'Pro',enterprise:'Enterprise'};
const toC=v=>{v=String(v||'').replace(/[,\s]/g,'').replace(/^EC\$/i,'');if(v==='')return null;const n=Number(v);return isFinite(n)&&n>=0?Math.round(n*100):NaN};
async function mount(el,sb){
 let D=null,msg=null,open=null;
 const say=(t,ok)=>{msg={t,ok}};
 const load=async()=>{const r=await sb.rpc('admin_template_requests',{p_status:null});
  if(r.error){el.innerHTML=/Could not find the function|schema cache/.test(r.error.message||'')?'<h2>Template requests</h2><div class="notice">Storefront templates are not switched on yet: run supabase/storefront_templates.sql in Supabase.</div>':'<h2>Template requests</h2><div class="notice err">'+esc(r.error.message)+'</div>';return false}
  D=r.data;return true};
 const quoteTxt=q=>!q?'':!q.eligible?'not eligible now ('+esc(TL[q.tier]||q.tier)+')':q.included?'EC$0 (Enterprise)':q.kind==='restore'?'EC$0 (restore)':!q.fee_set?'<span class="err-text">fee not set</span>':money(q.amount_cents)+(q.pro_discount_pct>0?' (Pro −'+(+q.pro_discount_pct)+'%)':'')+(q.kind==='change'?' change fee':' setup fee');
 const pendHtml=r=>`<li class="atq" id="atq-${esc(r.id)}"><div class="atq-h"><b>${esc(r.vendor_name)}</b> <span class="badge">${esc(TL[r.tier_now]||r.tier_now)}</span> wants <b>${esc(r.label)}</b> <span class="muted">(${r.request_type==='change'?'change':'new'} · ${esc(dt(r.created_at))})</span></div>
  <p class="muted">Quoted ${r.fee_quoted_cents==null?'not set':money(r.fee_quoted_cents)} on ${esc(TL[r.tier_at_request]||r.tier_at_request)} · would bill now: ${quoteTxt(r.quote_now)}${r.owner_email?' · '+esc(r.owner_email):''}</p>
  ${r.note?`<p>“${esc(r.note)}”</p>`:''}${r.custom_layout?'<p class="err-text">This shop has a custom layout. Switch it off on the Vendors tab first, or deny.</p>':''}
  ${open===r.id+':a'?`<form class="atq-f" data-af="${esc(r.id)}"><label>Note to the shop (optional)<input name="note" maxlength="300"></label><label class="chk"><input type="checkbox" name="waive"> <span>Waive the fee</span></label><label>Reason for waiving<input name="wr" maxlength="300" placeholder="e.g. Launch partner"></label><p class="muted"><small>Approving bills ${quoteTxt(r.quote_now)} through CC Cash (kind “template”). Anything not covered is invoiced; the template switches on when it is paid. Enterprise and waived requests switch on now.</small></p><p><button class="btn" type="submit">Approve</button> <button type="button" class="btn ghost" data-x>Back</button></p></form>`
   :open===r.id+':d'?`<form class="atq-f" data-df="${esc(r.id)}"><label>Reason for denying (the shop sees this)<textarea name="reason" rows="2" maxlength="300" required></textarea></label><p><button class="btn" type="submit">Deny</button> <button type="button" class="btn ghost" data-x>Back</button></p></form>`
   :`<p><button type="button" class="btn" data-a="${esc(r.id)}">Approve…</button> <button type="button" class="btn ghost" data-d="${esc(r.id)}">Deny…</button></p>`}</li>`;
 const payHtml=r=>{const b=r.bill||{},exp=r.decided_at?new Date(new Date(r.decided_at).getTime()+30*864e5):null;
  return `<li class="atq"><div class="atq-h"><b>${esc(r.vendor_name)}</b> · ${esc(r.label)} · <b>${money(b.invoice_cents)}</b> invoiced${b.from_funds_cents>0?' ('+money(b.from_funds_cents)+' already from CC Cash)':''}</div><p class="muted">Approved ${esc(dt(r.decided_at))}. Cancelled automatically on ${esc(dOnly(exp))} if unpaid (“Payment not received”, CC Cash returned).</p>
  ${open===r.id+':p'?`<form class="atq-f" data-pf="${esc(r.id)}"><label>Receipt or note<input name="note" maxlength="200" placeholder="e.g. Cash receipt 101"></label><p><button class="btn" type="submit">Mark paid</button> <button type="button" class="btn ghost" data-x>Back</button></p></form>`:`<p><button type="button" class="btn alt" data-p="${esc(r.id)}">Mark paid at the office…</button></p>`}</li>`};
 const STL={approved:'Approved',denied:'Denied',cancelled:'Cancelled'};
 const draw=()=>{const rq=D.requests||[],pend=rq.filter(r=>r.status==='pending'),pay=rq.filter(r=>r.state==='waiting_payment'),hist=rq.filter(r=>r.status!=='pending'&&r.state!=='waiting_payment').slice(0,30),F=D.fees||{};
  el.innerHTML=`<h2>Template requests</h2>${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
  <p class="muted">Shops on Plus+, Pro and Enterprise ask for a storefront template from their Studio. Enterprise: included. Pro: setup fee less the Pro discount. Plus+: full setup fee. Changes use the change fee (free on Enterprise).</p>
  <h3>Waiting for a decision (${pend.length})</h3>${pend.length?`<ul class="atq-list">${pend.map(pendHtml).join('')}</ul>`:'<p class="muted">No requests waiting.</p>'}
  <h3>Approved, waiting for payment (${pay.length})</h3>${pay.length?`<ul class="atq-list">${pay.map(payHtml).join('')}</ul>`:'<p class="muted">None.</p>'}
  <h3>Template fees</h3><form id="atf" class="atf" novalidate>${(F.templates||[]).map(t=>`<label>${esc(t.label)} setup fee (EC$)<input name="f_${esc(t.template_key)}" inputmode="decimal" value="${t.setup_fee_cents==null?'':(t.setup_fee_cents/100).toFixed(2)}" placeholder="not set"></label>`).join('')}
   <label>Pro discount (%)<input name="disc" inputmode="decimal" value="${F.pro_discount_pct==null?'':esc(+F.pro_discount_pct)}" placeholder="e.g. 20"></label>
   <label>Change fee (EC$)<input name="chg" inputmode="decimal" value="${F.change_fee_cents==null?'':(F.change_fee_cents/100).toFixed(2)}" placeholder="not set"></label>
   <p class="muted"><small>Leave a fee blank for “not set”: requests for it can only be approved with Waive fee. Changing fees does not change requests already approved.</small></p>
   <p><button class="btn" type="submit">Save fees</button></p></form>
  <h3>Shops with templates (${(D.shops||[]).length})</h3>${(D.shops||[]).length?`<div class="tblwrap"><table class="tbl"><thead><tr><th>Shop</th><th>Plan</th><th>Template</th><th>State</th><th></th></tr></thead><tbody>${D.shops.map(s=>{const stt=s.mode==='custom'?'Paused (custom layout)':s.live?(s.grace_until&&new Date(s.grace_until)>new Date()?'Grace until '+dOnly(s.grace_until):'Live'):s.mode==='template'?'Off (plan does not cover it)':'Switched off';
    return `<tr><td>${esc(s.vendor_name)}</td><td>${esc(TL[s.tier]||s.tier)}</td><td>${esc(s.label)} <small class="muted">(${esc(s.cover||'')})</small></td><td>${esc(stt)}</td><td>${s.mode==='template'?`<button type="button" class="btn ghost" data-off="${esc(s.vendor_id)}">Switch off</button>`:s.mode==='default'?`<button type="button" class="btn ghost" data-on="${esc(s.vendor_id)}" data-k="${esc(s.template_key)}">Restore</button>`:''}</td></tr>`}).join('')}</tbody></table></div>`:'<p class="muted">No shop has a template yet.</p>'}
  <h3>Recent decisions</h3>${hist.length?`<ul class="atq-hist">${hist.map(r=>`<li><b>${esc(r.vendor_name)}</b> · ${esc(r.label)} · ${esc(STL[r.status]||r.status)}${r.state==='live'?' (live)':''} · ${esc(dt(r.decided_at||r.updated_at))}${r.deny_reason?' · “'+esc(r.deny_reason)+'”':''}${r.cancel_reason?' · '+esc(r.cancel_reason):''}${r.fee_waived?' · fee waived: '+esc(r.waive_reason):r.fee_billed_cents>0?' · '+money(r.fee_billed_cents):''}</li>`).join('')}</ul>`:'<p class="muted">None yet.</p>'}`;
  msg=null;wire()};
 const act=async(fn,okText)=>{const r=await fn();if(r.error)say(r.error.message,false);else{say(okText,true);open=null}await load();draw()};
 const wire=()=>{
  el.querySelectorAll('[data-a]').forEach(b=>b.onclick=()=>{open=b.dataset.a+':a';draw()});
  el.querySelectorAll('[data-d]').forEach(b=>b.onclick=()=>{open=b.dataset.d+':d';draw();const t=el.querySelector('[data-df] textarea');t&&t.focus()});
  el.querySelectorAll('[data-p]').forEach(b=>b.onclick=()=>{open=b.dataset.p+':p';draw()});
  el.querySelectorAll('[data-x]').forEach(b=>b.onclick=()=>{open=null;draw()});
  el.querySelectorAll('[data-af]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();const w=f.waive.checked,wr=f.wr.value.trim();
   if(w&&wr.length<3){say('Give a reason for waiving the fee.',false);return draw()}
   await act(()=>sb.rpc('admin_template_request_approve',{p_request:f.dataset.af,p_note:f.note.value.trim()||null,p_waive:w,p_waive_reason:w?wr:null}),'Approved.')});
  el.querySelectorAll('[data-df]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();const rs=f.reason.value.trim();if(rs.length<3){say('Give the shop a reason for denying the request.',false);return draw()}
   await act(()=>sb.rpc('admin_template_request_deny',{p_request:f.dataset.df,p_reason:rs}),'Denied. The shop sees your reason.')});
  el.querySelectorAll('[data-pf]').forEach(f=>f.onsubmit=async e=>{e.preventDefault();await act(()=>sb.rpc('admin_template_invoice_mark_paid',{p_request:f.dataset.pf,p_note:f.note.value.trim()||null}),'Marked paid. The template is on.')});
  el.querySelectorAll('[data-off]').forEach(b=>b.onclick=async()=>{const n=prompt('Switch this template off? The shop keeps it and you can restore it free. Note (optional):','');if(n===null)return;await act(()=>sb.rpc('admin_set_vendor_template',{p_vendor:b.dataset.off,p_key:null,p_note:n||null}),'Template switched off.')});
  el.querySelectorAll('[data-on]').forEach(b=>b.onclick=async()=>{await act(()=>sb.rpc('admin_set_vendor_template',{p_vendor:b.dataset.on,p_key:b.dataset.k,p_note:null}),'Template restored.')});
  const ff=el.querySelector('#atf');if(ff)ff.onsubmit=async e=>{e.preventDefault();const fees={};let bad=null;
   (D.fees.templates||[]).forEach(t=>{const c=toC(ff['f_'+t.template_key].value);if(Number.isNaN(c))bad=t.label;fees[t.template_key]=c});
   const disc=ff.disc.value.trim()===''?null:Number(ff.disc.value),chg=toC(ff.chg.value);
   if(bad){say('Check the '+bad+' fee (numbers only, e.g. 500 or 500.00).',false);return draw()}
   if(disc!==null&&!(disc>=0&&disc<=100)){say('The Pro discount must be 0 to 100.',false);return draw()}
   if(Number.isNaN(chg)){say('Check the change fee.',false);return draw()}
   await act(()=>sb.rpc('admin_set_template_fees',{p_fees:fees,p_pro_discount_pct:disc,p_change_fee_cents:chg}),'Template fees saved.')};
 };
 el.innerHTML='<p class="muted">Loading…</p>';
 if(await load())draw();
}
C.adminTemplates={mount};
})();

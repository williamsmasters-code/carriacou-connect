// v1.23 Studio "Item options" (Storefront templates, Phase 2), shown inside the Storefront tab.
// Option groups (Size, Crust, Toppings, Extras...): required or optional, fewest / most picks, free picks and which picks are free
//   (cheapest, first chosen, or options marked Included), whole / half choices, one price or a price per size.
// Products: which groups an item uses (in order), free picks for that item, a preset (none, editable, or a locked set menu item)
//   and whether customers may add special instructions. Sold out switches work even while the template is paused.
// Options never count toward the plan's product limit; each dish or preset is one product. All rules live in storefront_options.sql.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const xcd=n=>'EC$'+Number(n||0).toFixed(2);
const notOn=m=>/Could not find the function|schema cache|does not exist/i.test(m||'');
const RULE={cheapest:'Cheapest picks are free',first:'First chosen are free',included:'Options marked Included are free'};
async function mount(el,o){
 const {sb,vendor}=o;let S=null,msg=null,edit=null,prodId='',prodForm=null;
 const say=(t,ok)=>{msg={t,ok}};
 const load=async()=>{const r=await sb.rpc('vendor_option_setup',{p_vendor:vendor.id});
  if(r.error){el.innerHTML='<h4>Item options</h4>'+(notOn(r.error.message)?'<div class="notice">Item options are not switched on yet. (Admin: run supabase/storefront_options.sql in Supabase.)</div>':'<div class="notice err">'+esc(r.error.message)+'</div>');return false}
  S=r.data;return true};
 const run=async(fn,okText)=>{const r=await fn();if(r.error){say(String(r.error.message||'Could not save.'),false);draw();return null}if(okText)say(okText,true);await load();draw();return r};
 const sizes=()=>S.groups.filter(g=>g.is_size&&g.active).flatMap(g=>g.options.filter(x=>x.active).map(x=>({id:x.id,name:x.name,group:g.name})));
 const ruleText=g=>(g.is_size?'Size · ':'')+(g.required?'Required':'Optional')+' · '+(g.max_picks===1?'1 choice':(g.min_picks?g.min_picks+' to ':'up to ')+g.max_picks+' choices')+(g.free_rule==='included'?' · '+RULE.included:g.free_picks>0?' · '+g.free_picks+' free ('+(g.free_rule==='first'?'first chosen':'cheapest')+')':'')+(g.allow_half?' · halves allowed':'')+(g.price_mode==='per_size'?' · price per size':'');
 const groupCard=g=>`<li class="ops-g${g.active?'':' off'}"><div class="ops-gh"><b>${esc(g.name)}</b>${g.active?'':' <span class="sfs-pill off">Archived</span>'}<small class="muted">${esc(ruleText(g))}</small></div>
  <div class="ops-chips">${g.options.filter(x=>x.active).map(x=>`<button type="button" class="ops-chip${x.sold_out?' out':''}" data-so="${esc(x.id)}" data-v="${x.sold_out?0:1}" title="${x.sold_out?'Sold out: tap to sell again':'Tap to mark sold out'}"${S.can_edit?'':' disabled'}>${esc(x.name)}${Number(x.price_xcd)>0?' '+xcd(x.price_xcd):''}${x.sold_out?' · Sold out':''}</button>`).join('')||'<span class="muted">No options yet</span>'}</div>
  ${S.can_edit&&S.template_live?`<p class="ops-acts"><button type="button" class="btn ghost" data-ge="${esc(g.id)}">Edit</button> <button type="button" class="btn ghost" data-ga="${esc(g.id)}" data-v="${g.active?0:1}">${g.active?'Archive':'Restore'}</button></p>`:S.can_edit&&!g.active?'':''}</li>`;
 const editorHtml=()=>{const g=edit,sz=sizes().filter(s=>!g.is_size);
  return `<form class="ops-ed sfs-box" id="ops-ed" novalidate><h4>${g.id?'Edit':'New'} option group</h4>
   <label>Group name<input data-f="name" maxlength="60" value="${esc(g.name)}" placeholder="e.g. Toppings"></label>
   <label class="chk"><input type="checkbox" data-f="is_size"${g.is_size?' checked':''}> This is the size group (Small, Medium, Large: one choice, sets the price of per-size options)</label>
   <label class="chk"><input type="checkbox" data-f="required"${g.required?' checked':''}> Customers must choose from this group</label>
   <div class="ops-row"><label>Fewest picks<input type="number" min="0" max="30" data-f="min_picks" value="${g.min_picks}"${g.is_size?' disabled':''}></label><label>Most picks<input type="number" min="1" max="30" data-f="max_picks" value="${g.is_size?1:g.max_picks}"${g.is_size?' disabled':''}></label></div>
   <div class="ops-row"><label>Free picks<input type="number" min="0" max="30" data-f="free_picks" value="${g.free_picks}"></label><label>Which are free<select data-f="free_rule">${Object.entries(RULE).map(([k,v])=>`<option value="${k}"${g.free_rule===k?' selected':''}>${v}</option>`).join('')}</select></label></div>
   <label class="chk"><input type="checkbox" data-f="allow_half"${g.allow_half?' checked':''}${g.is_size?' disabled':''}> Allow left half / right half (a half costs the full price)</label>
   <label>Prices<select data-f="price_mode"${g.is_size?' disabled':''}><option value="flat"${g.price_mode!=='per_size'?' selected':''}>One price for every size</option><option value="per_size"${g.price_mode==='per_size'?' selected':''}>A price for each size</option></select></label>
   <div class="tablewrap ops-optsw"><table class="ops-opts"><thead><tr><th>Option</th><th>${g.price_mode==='per_size'&&!g.is_size?'Default EC$':'EC$'}</th>${g.price_mode==='per_size'&&!g.is_size?sz.map(s=>`<th>${esc(s.name)}</th>`).join(''):''}<th title="Free when the group gives free picks to options marked Included">Incl.</th><th>Sold out</th><th></th></tr></thead><tbody>
   ${g.options.map((x,i)=>`<tr><td><input data-o="${i}" data-k="name" maxlength="60" value="${esc(x.name)}" aria-label="Option name"></td><td><input data-o="${i}" data-k="price_xcd" type="number" min="0" step="0.01" value="${esc(x.price_xcd)}" aria-label="Price"></td>
    ${g.price_mode==='per_size'&&!g.is_size?sz.map(s=>`<td><input data-o="${i}" data-sp="${esc(s.id)}" type="number" min="0" step="0.01" value="${x.size_prices&&x.size_prices[s.id]!=null?esc(x.size_prices[s.id]):''}" aria-label="${esc(x.name)} price for ${esc(s.name)}"></td>`).join(''):''}
    <td><input type="checkbox" data-o="${i}" data-k="included"${x.included?' checked':''} aria-label="Included"></td><td><input type="checkbox" data-o="${i}" data-k="sold_out"${x.sold_out?' checked':''} aria-label="Sold out"></td><td><button type="button" class="ci-rm" data-orm="${i}" aria-label="Remove ${esc(x.name)}">✕</button></td></tr>`).join('')}</tbody></table></div>
   ${g.price_mode==='per_size'&&!g.is_size&&!sz.length?'<p class="notice">Make a size group first, then you can set a price for each size here.</p>':''}
   <p class="muted"><small>Removed options are archived, not deleted: past orders keep their names and prices.</small></p>
   <p><button type="button" class="btn ghost" id="ops-oadd">Add option</button></p>
   <p><button type="submit" class="btn">Save group</button> <button type="button" class="btn ghost" id="ops-cancel">Cancel</button></p></form>`};
 const prodHtml=()=>{const P=S.products.find(p=>p.id===prodId);if(!P)return '';const f=prodForm;let act=S.groups.filter(g=>g.active);
  const used=f.groups.map(x=>act.find(g=>g.id===x.group_id)).filter(Boolean);
  const pz=S.template_live==='pizzeria'&&!!C.pzSortGroups;if(pz)act=C.pzSortGroups(act); // v1.36.1 show the pizza sections in the order customers see them
  return `<div class="sfs-box ops-prod" id="ops-prod"><h4>${esc(P.name)} <small class="muted">${xcd(P.price_xcd)} base price</small></h4>
   <p class="muted">${pz?'Tick the groups this item uses. Customers always see the pizza sections as Size, Crust, Cheese, Sauce, Toppings, then any other group.':'Tick the groups this item uses, in the order customers see them.'}</p>
   <ul class="ops-links">${act.map(g=>{const li=f.groups.find(x=>x.group_id===g.id);return `<li><label class="chk"><input type="checkbox" data-lg="${esc(g.id)}"${li?' checked':''}> <b>${esc(g.name)}</b> <small class="muted">${esc(ruleText(g))}</small></label>${li?`<label class="ops-fo">Free picks on this item<input type="number" min="0" max="30" data-fo="${esc(g.id)}" value="${li.free_picks_override==null?'':li.free_picks_override}" placeholder="${g.free_picks}"></label>`:''}</li>`}).join('')||'<li class="muted">Make an option group first.</li>'}</ul>
   <label>Preset<select id="ops-pm"><option value="none"${f.preset_mode==='none'?' selected':''}>No preset: customers choose</option><option value="editable"${f.preset_mode==='editable'?' selected':''}>Preset, customers can change it</option><option value="locked"${f.preset_mode==='locked'?' selected':''}>Set menu item: locked, adds in one tap</option></select></label>
   ${f.preset_mode!=='none'?`<div class="ops-preset"><p class="muted">The preset's choices:</p>${(pz?C.pzSortGroups(used):used).map(g=>`<fieldset><legend>${esc(g.name)}</legend>${g.options.filter(x=>x.active).map(x=>`<label class="chk"><input type="${g.is_size||g.max_picks===1?'radio':'checkbox'}" name="pd_${esc(g.id)}" data-pd="${esc(x.id)}"${f.defaults.includes(x.id)?' checked':''}> ${esc(x.name)}</label>`).join('')}</fieldset>`).join('')}</div>`:''}
   <label class="chk"><input type="checkbox" id="ops-note"${f.line_note_enabled?' checked':''}> Customers can add special instructions (up to 200 characters)</label>
   <p class="muted"><small>This item counts as one product toward your plan's limit, whatever its options.</small></p>
   <p><button type="button" class="btn" id="ops-psave">Save item options</button></p></div>`};
 const draw=()=>{if(!S)return;
  el.innerHTML=`<h4 id="ops-top">Item options</h4>${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   ${S.template_live?'<p class="muted">Sizes, crusts, toppings and extras for your items. Customers choose on your shop page and the price is worked out by Carriacou Connect. Options do not count toward your product limit.</p>':'<div class="notice">Item options work while your storefront template is live. Items with options cannot be ordered while it is paused, but you can still mark options sold out.</div>'}
   ${S.can_edit?'':'<p class="muted">Only the shop owner or a sub-admin can change item options.</p>'}
   <ul class="ops-gl">${(S.template_live==='pizzeria'&&C.pzSortGroups?C.pzSortGroups(S.groups):S.groups).map(groupCard).join('')||'<li class="muted">No option groups yet.</li>'}</ul>
   ${S.can_edit&&S.template_live&&!edit?'<p><button type="button" class="btn alt" id="ops-new">New option group</button></p>':''}
   ${edit?editorHtml():''}
   ${S.can_edit&&S.template_live?`<h4>Items</h4><label>Choose an item<select id="ops-pick"><option value="">Choose…</option>${S.products.filter(p=>p.active).map(p=>`<option value="${esc(p.id)}"${p.id===prodId?' selected':''}>${esc(p.name)}${p.has_options?' (has options)':''}${p.preset_mode==='locked'?' · set menu':''}</option>`).join('')}</select></label>${prodId?prodHtml():''}`:''}`;
  msg=null;wire()};
 const blank=()=>({id:null,name:'',is_size:false,required:false,min_picks:0,max_picks:1,free_picks:0,free_rule:'cheapest',allow_half:false,price_mode:'flat',options:[{id:null,name:'',price_xcd:0,included:false,sold_out:false,size_prices:{}}]});
 const readEd=()=>{const f=el.querySelector('#ops-ed');if(!f)return;const v=k=>f.querySelector('[data-f="'+k+'"]');
  edit.name=v('name').value;edit.is_size=v('is_size').checked;edit.required=v('required').checked;edit.min_picks=+v('min_picks').value||0;edit.max_picks=+v('max_picks').value||1;
  edit.free_picks=+v('free_picks').value||0;edit.free_rule=v('free_rule').value;edit.allow_half=v('allow_half').checked;edit.price_mode=v('price_mode').value;
  if(edit.is_size){edit.max_picks=1;edit.allow_half=false;edit.price_mode='flat';edit.min_picks=edit.required?1:0}
  f.querySelectorAll('[data-o][data-k]').forEach(i=>{const x=edit.options[+i.dataset.o];x[i.dataset.k]=i.type==='checkbox'?i.checked:i.dataset.k==='price_xcd'?(i.value===''?0:+i.value):i.value});
  f.querySelectorAll('[data-sp]').forEach(i=>{const x=edit.options[+i.dataset.o];x.size_prices=x.size_prices||{};if(i.value==='')delete x.size_prices[i.dataset.sp];else x.size_prices[i.dataset.sp]=+i.value})};
 const readProd=()=>{const b=el.querySelector('#ops-prod');if(!b)return;
  const was=prodForm.groups;prodForm.groups=[];b.querySelectorAll('[data-lg]').forEach(i=>{if(i.checked){const old=was.find(x=>x.group_id===i.dataset.lg);const fo=b.querySelector('[data-fo="'+i.dataset.lg+'"]');prodForm.groups.push({group_id:i.dataset.lg,free_picks_override:fo&&fo.value!==''?+fo.value:(old?old.free_picks_override:null)})}});
  // keep the order they were ticked in: existing ones first
  prodForm.groups.sort((a,b2)=>{const ia=was.findIndex(x=>x.group_id===a.group_id),ib=was.findIndex(x=>x.group_id===b2.group_id);return (ia<0?99:ia)-(ib<0?99:ib)});
  prodForm.preset_mode=b.querySelector('#ops-pm').value;prodForm.line_note_enabled=b.querySelector('#ops-note').checked;
  const pd=[...b.querySelectorAll('[data-pd]')];if(pd.length)prodForm.defaults=pd.filter(i=>i.checked).map(i=>i.dataset.pd)};
 const wire=()=>{
  el.querySelectorAll('[data-so]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('vendor_option_sold_out',{p_vendor:vendor.id,p_option:b.dataset.so,p_sold_out:b.dataset.v==='1'}),b.dataset.v==='1'?'Marked sold out.':'Back on sale.'));
  el.querySelectorAll('[data-ga]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('vendor_option_group_set_active',{p_vendor:vendor.id,p_group:b.dataset.ga,p_active:b.dataset.v==='1'}),b.dataset.v==='1'?'Group restored.':'Group archived. Items using it no longer show it.'));
  el.querySelectorAll('[data-ge]').forEach(b=>b.onclick=()=>{const g=S.groups.find(x=>x.id===b.dataset.ge);edit=JSON.parse(JSON.stringify(g));edit.options=edit.options.filter(x=>x.active);draw();el.querySelector('#ops-ed input').focus()});
  const nw=el.querySelector('#ops-new');if(nw)nw.onclick=()=>{edit=blank();draw();el.querySelector('#ops-ed input').focus()};
  const f=el.querySelector('#ops-ed');if(f){
   f.querySelectorAll('[data-f="is_size"],[data-f="price_mode"]').forEach(i=>i.onchange=()=>{readEd();draw()});
   f.querySelector('#ops-oadd').onclick=()=>{readEd();if(edit.options.length>=40){say('Up to 40 options in a group.',false);return draw()}edit.options.push({id:null,name:'',price_xcd:0,included:false,sold_out:false,size_prices:{}});draw();const ins=el.querySelectorAll('#ops-ed [data-k="name"]');ins[ins.length-1].focus()};
   f.querySelectorAll('[data-orm]').forEach(b=>b.onclick=()=>{readEd();edit.options.splice(+b.dataset.orm,1);draw()});
   f.querySelector('#ops-cancel').onclick=()=>{edit=null;draw()};
   f.onsubmit=async e=>{e.preventDefault();readEd();if(edit.options.some(x=>!String(x.name).trim())){say('Give every option a name, or remove the empty row.',false);return draw()}
    const body={id:edit.id,name:edit.name.trim(),is_size:edit.is_size,required:edit.required,min_picks:edit.min_picks,max_picks:edit.max_picks,free_picks:edit.free_picks,free_rule:edit.free_rule,allow_half:edit.allow_half,price_mode:edit.price_mode,
     options:edit.options.map(x=>({id:x.id,name:String(x.name).trim(),price_xcd:x.price_xcd,included:!!x.included,sold_out:!!x.sold_out,size_prices:edit.price_mode==='per_size'?x.size_prices||{}:{}}))};
    const r=await run(()=>sb.rpc('vendor_option_group_save',{p_vendor:vendor.id,p:body}),'Option group saved.');if(r){edit=null;draw()}}}
  const pk=el.querySelector('#ops-pick');if(pk)pk.onchange=()=>{prodId=pk.value;const P=S.products.find(p=>p.id===prodId);
   prodForm=P?{groups:(P.links||[]).map(l=>({group_id:l.group_id,free_picks_override:l.free_picks_override})),preset_mode:P.preset_mode||'none',line_note_enabled:!!P.line_note_enabled,defaults:(P.preset_defaults||[]).map(x=>typeof x==='string'?x:x.option_id)}:null;draw()};
  const pb=el.querySelector('#ops-prod');if(pb){
   pb.querySelectorAll('[data-lg],#ops-pm').forEach(i=>i.onchange=()=>{readProd();draw()});
   pb.querySelectorAll('[data-pd]').forEach(i=>i.onchange=()=>readProd());
   pb.querySelector('#ops-psave').onclick=()=>{readProd();
    run(()=>sb.rpc('vendor_product_options_save',{p_vendor:vendor.id,p_product:prodId,p:{groups:prodForm.groups,preset_mode:prodForm.preset_mode,line_note_enabled:prodForm.line_note_enabled,preset_defaults:prodForm.preset_mode==='none'?null:prodForm.defaults.map(id=>({option_id:id,placement:'whole'}))}}),'Item options saved.')}}
 };
 el.innerHTML='<p class="muted">Loading item options…</p>';
 if(await load())draw();
}
C.optionsStudio={mount};
})();

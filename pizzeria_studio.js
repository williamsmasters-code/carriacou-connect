// v1.24 Studio "Pizzeria tools", "Deals" and "Specials strip" (Storefront templates, Phase 3), shown in the Storefront tab.
// Pizzeria shops: Pizza Builder setup (ready-made Size, Crust, Sauce, Cheese and Toppings groups with halves and per-size prices, plus
//   an optional "Build your own pizza" item), preset pizzas made from the base pizza (editable or locked, the From price is worked out by
//   the server), Sold out today buttons for whole items (toppings use the chips in Item options) and Pizzeria insights.
// Every template shop: combo deals (e.g. 2 large pizzas + 2 drinks for EC$75) and the specials strip. Deals and campaign codes never
//   add up: checkout keeps whichever saves the customer more. All rules live in supabase/storefront_pizzeria.sql.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const xcd=n=>'EC$'+Number(n||0).toFixed(2);
const TZ='America/Grenada';
const notOn=m=>/Could not find the function|schema cache|does not exist/i.test(m||'');
const dShort=d=>d?new Date(d).toLocaleDateString('en-US',{timeZone:TZ,day:'numeric',month:'short',year:'numeric'}):'';
const toLocal=d=>{if(!d)return '';const x=new Date(d);const p=new Intl.DateTimeFormat('en-CA',{timeZone:TZ,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hour12:false}).formatToParts(x).reduce((a,q)=>(a[q.type]=q.value,a),{});return `${p.year}-${p.month}-${p.day}T${p.hour==='24'?'00':p.hour}:${p.minute}`};
const fromLocal=v=>v?v+':00-04:00':null;   // Carriacou time (AST, no daylight saving)
// v1.27 half-and-half topping prices (one setting per group that allows halves; the server applies it to every order)
const HM={full:'Full price',half:'Half price',paired:'Paired halves',custom:'Your own half prices'};
const hmText=g=>g.half_mode==='paired'?`Paired halves · ${g.half_pair_rule==='lesser'?'lesser':'greater'} price · unpaired half at ${g.half_unpaired==='full'?'full':'half'} price`:HM[g.half_mode||'half'];
const partsText=d=>(d.slots||[]).map(s=>s.qty+' × '+s.label).join(' + ');
async function mount(el,o){
 const {sb,vendor}=o;const pizzeria=o.templateKey==='pizzeria';const canAn=!!(o.can&&o.can('analytics'));
 let S=null,OS=null,msg=null,dEd=null,pEd=null,pData=null,spec=null,ins=null,last=null,seq=0;
 const say=(t,ok)=>{msg={t,ok}};
 const load=async()=>{const r=await sb.rpc('vendor_promos',{p_vendor:vendor.id});
  if(r.error){el.innerHTML='<h4>Deals and specials</h4>'+(notOn(r.error.message)?'<div class="notice">Deals are not switched on yet. (Admin: run supabase/storefront_pizzeria.sql in Supabase.)</div>':'<div class="notice err">'+esc(r.error.message)+'</div>');return false}
  S=r.data;if(pizzeria){const q=await sb.rpc('vendor_option_setup',{p_vendor:vendor.id});OS=q.error?null:q.data}
  if(spec===null)spec=(S.specials||[]).map(x=>({product_id:x.product_id,deal_id:x.deal_id,label:x.label||'',starts_at:x.starts_at,ends_at:x.ends_at}));
  return true};
 const run=async(fn,okText,after)=>{const r=await fn();if(r.error){say(String(r.error.message||'Could not save.'),false);draw();return null}if(okText)say(okText,true);if(after)after(r);await load();draw();return r};
 const prodName=id=>(S.products.find(p=>p.id===id)||{}).name||'(removed item)';
 const ed=S=>S&&S.can_edit&&S.template_live;
 // ---------- Pizza Builder setup ----------
 const groupsOf=()=>OS?OS.groups.filter(g=>g.active):[];
 const hasBuilder=()=>groupsOf().some(g=>g.is_size)&&groupsOf().some(g=>g.allow_half);
 const bases=()=>S.products.filter(p=>p.has_options&&p.preset_mode==='none'&&p.active);
 const presets=()=>S.products.filter(p=>p.preset_mode!=='none');
 const starterHtml=()=>`<details class="pz-sec" ${hasBuilder()?'':'open'}><summary><b>Pizza Builder setup</b> ${hasBuilder()?'<span class="sfs-pill ok">Ready</span>':'<span class="sfs-pill wait">Not set up</span>'}</summary>
  <p>Start with a ready-made set of groups: <b>Size</b> (Small, Medium, Large), <b>Crust</b>, <b>Cheese</b>, <b>Sauce</b> and <b>Toppings</b> (whole or half-and-half, a price for each size). Then edit, rename or archive them in Item options below. Groups you already have (same name) are kept as they are.</p>
  ${ed(S)?`<form id="pz-start" class="pz-row"><label>Base price of the pizza (EC$)<input id="pz-base" type="number" min="0" max="10000" step="0.01" value="20" inputmode="decimal"></label>
   <label class="chk"><input type="checkbox" id="pz-mk" checked> Also add a "Build your own pizza" item in a Pizzas section (one product on your plan; option groups never count)</label>
   <button class="btn" type="submit">${hasBuilder()?'Add any missing pizza groups':'Set up the Pizza Builder'}</button></form>`:'<p class="muted">Only the shop owner or a sub-admin can change this, while the template is live.</p>'}</details>`;

 // ---------- v1.27 Half-and-half prices ----------
 let hEd={};
 const halfGroups=()=>groupsOf().filter(g=>g.allow_half);
 const wholeP=(g,x)=>{if(g.price_mode!=='per_size')return Number(x.price_xcd);const v=Object.values(x.size_prices||{}).map(Number);return v.length?Math.max(...v):Number(x.price_xcd)};
 const halfExample=(g,h)=>{const ts=g.options.filter(x=>x.active).slice().sort((a,b)=>wholeP(g,a)-wholeP(g,b));if(ts.length<2)return '';
  const a=ts[0],b=ts[ts.length-1],pa=wholeP(g,a),pb=wholeP(g,b),r2=n=>Math.round(n*100)/100;
  const hv=x=>{const p=wholeP(g,x);if(h.mode==='full')return p;if(h.mode==='half')return r2(p/2);const c=h.custom[x.id];return c!==''&&c!=null&&!isNaN(+c)?+c:r2(p/2)};
  const t=h.mode==='paired'?(h.pair_rule==='lesser'?Math.min(pa,pb):Math.max(pa,pb)):hv(a)+hv(b);
  return `<p class="pz-hex" role="note">Example${g.price_mode==='per_size'?' (largest size)':''}: <b>${esc(a.name)}</b> on the left (${xcd(pa)} whole) + <b>${esc(b.name)}</b> on the right (${xcd(pb)} whole) = <b>${xcd(t)}</b> for the two halves${h.mode==='paired'?' (charged as one topping)':''}.</p>`};
 const halfHtml=()=>!pizzeria||!halfGroups().length?'':`<details class="pz-sec" id="pz-half"><summary><b>Half-and-half prices</b> ${halfGroups().map(g=>`<span class="sfs-pill ok">${esc(g.name)}: ${esc(HM[g.half_mode||'half'])}</span>`).join(' ')}</summary>
  <p>Choose what a topping costs when a customer puts it on only one half of the pizza. The same rule is used for the price in the Pizza Builder and for the order total.</p>
  ${halfGroups().map(g=>{const h=hEd[g.id]||(hEd[g.id]={mode:g.half_mode||'half',pair_rule:g.half_pair_rule||'greater',unpaired:g.half_unpaired||'half',custom:Object.fromEntries(g.options.map(x=>[x.id,x.half_price_xcd==null?'':String(x.half_price_xcd)]))});
   const dis=ed(S)?'':' disabled';
   return `<form class="pz-hf" data-hg="${esc(g.id)}"><fieldset${dis}><legend><b>${esc(g.name)}</b> <small class="muted">now: ${esc(hmText(g))}</small></legend>
   ${[['half','Half price per half','A topping on one half costs half its price, rounded to the cent (the default).'],
      ['full','Full price per half','A topping on one half costs the same as on the whole pizza (how it worked before v1.27).'],
      ['paired','Paired halves','A left-half topping and a right-half topping are charged as one topping.'],
      ['custom','Your own half price for each topping','Type a half price for any topping; blank means half its price.']].map(([k,t,d])=>`<label class="pz-hm"><input type="radio" name="hm_${esc(g.id)}" value="${k}"${h.mode===k?' checked':''}> <b>${t}</b><small>${d}</small></label>`).join('')}
   ${h.mode==='paired'?`<div class="pz-row"><label>Charge the pair at the<select data-hpr><option value="greater"${h.pair_rule==='greater'?' selected':''}>greater (dearer) of the two prices</option><option value="lesser"${h.pair_rule==='lesser'?' selected':''}>lesser (cheaper) of the two prices</option></select></label>
     <label>A half with no partner costs<select data-hun><option value="half"${h.unpaired==='half'?' selected':''}>half its price</option><option value="full"${h.unpaired==='full'?' selected':''}>its full price</option></select></label></div>
     <p class="muted small">Pairs are made dearest left with dearest right, then the next two, and so on. Two halves on the same side are never a pair.</p>`:''}
   ${h.mode==='custom'?`<table class="pz-ht"><thead><tr><th scope="col">Topping</th><th scope="col">Whole</th><th scope="col">Half price (EC$)</th></tr></thead><tbody>${g.options.filter(x=>x.active).map(x=>{const w=wholeP(g,x);
     return `<tr><th scope="row">${esc(x.name)}</th><td>${g.price_mode==='per_size'?'up to ':''}${xcd(w)}</td><td><input type="number" min="0" max="10000" step="0.01" inputmode="decimal" data-hc="${esc(x.id)}" value="${esc(h.custom[x.id])}" placeholder="${(Math.round(w*50)/100).toFixed(2)} (half)" aria-label="Half price for ${esc(x.name)}"></td></tr>`}).join('')}</tbody></table>
     <p class="muted small">The custom half price is the same for every size. Leave a box blank to charge half of that size's price.</p>`:''}
   ${halfExample(g,h)}
   ${ed(S)?'<button class="btn" type="submit">Save half-and-half prices</button>':'<p class="muted">Only the shop owner or a sub-admin can change this, while the template is live.</p>'}</fieldset></form>`}).join('')}</details>`;
 // ---------- Preset pizzas ----------
 const presetForm=()=>{if(!pEd)return '';const P=pData;
  return `<form id="pz-pf" class="sfs-box pz-pf"><h4>${pEd.id?'Edit':'New'} preset pizza</h4>
   <label>Base pizza<select id="pz-pb">${bases().map(b=>`<option value="${esc(b.id)}"${b.id===pEd.base?' selected':''}>${esc(b.name)}</option>`).join('')}</select></label>
   <label>Name<input id="pz-pn" maxlength="120" value="${esc(pEd.name)}" placeholder="e.g. Pepperoni Classic"></label>
   <label>Description (optional)<input id="pz-pd" maxlength="500" value="${esc(pEd.desc)}" placeholder="e.g. Large, tomato, mozzarella, pepperoni"></label>
   <fieldset class="pz-mode"><legend>Customers can</legend><label class="chk"><input type="radio" name="pz-pm" value="editable"${pEd.mode!=='locked'?' checked':''}> change it in the Pizza Builder (editable)</label><label class="chk"><input type="radio" name="pz-pm" value="locked"${pEd.mode==='locked'?' checked':''}> only add it as it is, in one tap (locked)</label></fieldset>
   ${P?P.groups.map(g=>`<fieldset class="pz-dg"><legend>${esc(g.name)}${g.required?' <small>(required)</small>':''}</legend>${g.options.map(x=>{const c=pEd.sel.find(s=>s.option_id===x.id);
     return `<span class="pz-dopt"><label class="chk"><input type="${g.is_size||g.max_picks===1?'radio':'checkbox'}" name="pzd_${esc(g.id)}" data-dg="${esc(g.id)}" value="${esc(x.id)}"${c?' checked':''}> ${esc(x.name)}</label>${g.allow_half&&c?`<select data-dpl="${esc(x.id)}" aria-label="Where: ${esc(x.name)}">${['whole','left','right'].map(pl=>`<option value="${pl}"${c.placement===pl?' selected':''}>${pl==='whole'?'Whole':pl==='left'?'Left half':'Right half'}</option>`).join('')}</select>`:''}</span>`}).join('')}</fieldset>`).join(''):'<p class="muted">Loading the choices…</p>'}
   <p class="pz-from" aria-live="polite">${last?last.ok?`From price (worked out by the server): <b>${xcd(last.regular_unit_price_xcd!=null?last.regular_unit_price_xcd:last.unit_price_xcd)}</b>${pEd.price!==''&&pEd.price!=null&&last.regular_unit_price_xcd!=null&&Number(pEd.price)<Number(last.regular_unit_price_xcd)?` · saving ${xcd(Number(last.regular_unit_price_xcd)-Number(pEd.price))}`:''}<br><small>${esc(last.summary||'')}</small>`:`<span class="opterr">${esc(last.error)}</span>`:''}</p>
   <label>Custom price (optional, EC$)<input id="pz-pp" type="number" min="0" max="100000" step="0.01" inputmode="decimal" value="${esc(pEd.price==null||pEd.price===''?'':pEd.price)}" placeholder="Leave blank to use the build-your-own price"></label>
   <p class="muted"><small>Charged at this price when set. Adding a topping adds that topping's listed price; taking one off does not reduce the custom price.</small></p>
   <p><button class="btn" type="submit">Save preset</button> <button type="button" class="btn ghost" id="pz-px">Cancel</button></p><p class="muted"><small>Each preset is one product on your plan. Add a photo from the Products tab.</small></p></form>`};
 const presetsHtml=()=>`<details class="pz-sec"${pEd?' open':''}><summary><b>Preset pizzas</b> <span class="muted">(${presets().length})</span></summary>
  <p class="muted">Ready-made pizzas such as Pepperoni or Veggie Supreme, made from your build-your-own pizza. Editable presets open in the builder already filled in; locked ones add to the cart in one tap.</p>
  <ul class="pz-plist">${presets().map(p=>`<li><b>${esc(p.name)}</b> <span class="sfs-pill ${p.preset_mode==='locked'?'off':'ok'}">${p.preset_mode==='locked'?'Locked':'Editable'}</span>${p.active?'':' <small class="muted">(hidden)</small>'}${ed(S)&&bases().length?` <button type="button" class="btn ghost" data-pe="${esc(p.id)}">Edit</button>`:''}</li>`).join('')||'<li class="muted">No presets yet.</li>'}</ul>
  ${ed(S)?(bases().length?(pEd?'':'<p><button type="button" class="btn ghost" id="pz-pnew">+ New preset pizza</button></p>'):'<p class="muted">Set up the Pizza Builder first: presets are made from a build-your-own pizza.</p>'):''}${presetForm()}</details>`;
 // ---------- Sold out today ----------
 const soldHtml=()=>`<details class="pz-sec"><summary><b>Sold out today</b> ${S.products.filter(p=>p.sold_out).length?`<span class="sfs-pill no">${S.products.filter(p=>p.sold_out).length} sold out</span>`:''}</summary>
  <p class="muted">One tap marks a whole item sold out until 4 AM tomorrow (Carriacou time), when it comes back by itself. For single toppings, tap the topping chips in Item options.</p>
  <ul class="pz-sold">${S.products.filter(p=>p.active).map(p=>`<li><span>${esc(p.name)}</span><button type="button" class="btn ${p.sold_out?'':'ghost'}" data-so="${esc(p.id)}" data-v="${p.sold_out?0:1}"${S.can_edit?'':' disabled'}>${p.sold_out?'Sold out: sell again':'Mark sold out today'}</button></li>`).join('')}</ul></details>`;
 // ---------- Deals ----------
 const dState=d=>!d.active?['Off','off']:d.running?['Running','ok']:d.starts_at&&new Date(d.starts_at)>new Date()?['Starts '+dShort(d.starts_at),'wait']:['Ended','off'];
 const sizes=()=>S.sizes||[];
 const slotHtml=(s,i)=>`<fieldset class="pz-slot" data-slot="${i}"><legend>Part ${i+1}</legend>
   <div class="pz-row"><label>How many<input type="number" min="1" max="10" data-sq value="${esc(s.qty)}"></label><label>Name shown to customers (optional)<input maxlength="40" data-sl value="${esc(s.label||'')}" placeholder="e.g. Large pizza"></label></div>
   <p class="muted"><small>Any of these items:</small></p><div class="pz-checks">${S.products.filter(p=>p.active||s.product_ids.includes(p.id)).map(p=>`<label class="chk"><input type="checkbox" data-sp value="${esc(p.id)}"${s.product_ids.includes(p.id)?' checked':''}> ${esc(p.name)}</label>`).join('')}</div>
   ${sizes().length?`<p class="muted"><small>Only in these sizes (none ticked = any size):</small></p><div class="pz-checks">${sizes().map(z=>`<label class="chk"><input type="checkbox" data-sz value="${esc(z.id)}"${(s.size_option_ids||[]).includes(z.id)?' checked':''}> ${esc(z.name)}</label>`).join('')}</div>`:''}
   ${dEd.slots.length>1?`<button type="button" class="btn ghost" data-srm="${i}">Remove this part</button>`:''}</fieldset>`;
 const dealForm=()=>!dEd?'':`<form id="pz-df" class="sfs-box"><h4>${dEd.id?'Edit':'New'} deal</h4>
   <label>Deal name<input id="pz-dn" maxlength="60" value="${esc(dEd.name)}" placeholder="e.g. Family combo"></label>
   <label>Description (optional)<input id="pz-dd" maxlength="200" value="${esc(dEd.description||'')}" placeholder="e.g. Two large pizzas and two drinks"></label>
   <div class="pz-row"><label>Deal price (EC$)<input id="pz-dp" type="number" min="0.01" max="10000" step="0.01" inputmode="decimal" value="${esc(dEd.price_xcd||'')}"></label><label>Uses per order<input id="pz-dm" type="number" min="1" max="20" value="${esc(dEd.max_per_order||5)}"></label></div>
   ${dEd.slots.map(slotHtml).join('')}
   ${dEd.slots.length<4?'<p><button type="button" class="btn ghost" id="pz-sadd">+ Add a part</button></p>':''}
   <label class="chk"><input type="checkbox" id="pz-dx"${dEd.extras_included?' checked':''}> Extras included (toppings and other paid choices are covered too). Off: the deal covers each item with its size, and extras are charged as usual.</label>
   <div class="pz-row"><label>Starts (optional)<input type="datetime-local" id="pz-ds" value="${esc(toLocal(dEd.starts_at))}"></label><label>Ends (optional)<input type="datetime-local" id="pz-de" value="${esc(toLocal(dEd.ends_at))}"></label></div>
   <label class="chk"><input type="checkbox" id="pz-da"${dEd.active!==false?' checked':''}> Deal is on</label>
   <p class="muted"><small>Customers do not need a code: the deal is applied at checkout when the cart has the items, only when it saves them money. Deals and campaign codes never add up: checkout keeps whichever saves the customer more. Times are Carriacou time (AST).</small></p>
   <p><button class="btn" type="submit">Save deal</button> <button type="button" class="btn ghost" id="pz-dx2">Cancel</button></p></form>`;
 const dealsHtml=()=>`<details class="pz-sec" open><summary><b>Deals and combos</b> <span class="muted">(${S.deals.filter(d=>d.running).length} running)</span></summary>
  <ul class="pz-dlist">${S.deals.map(d=>{const [l,c]=dState(d);return `<li class="${d.active?'':'off'}"><div><b>${esc(d.name)}</b> <span class="sfs-pill ${c}">${esc(l)}</span> <b class="pz-dp">${xcd(d.price_xcd)}</b><br><small>${esc(partsText(d))}${d.extras_included?' · extras included':''}${d.max_per_order>1?' · up to '+d.max_per_order+' per order':' · once per order'}${d.ends_at?' · until '+esc(dShort(d.ends_at)):''}</small></div>
   ${S.can_edit?`<p>${S.template_live?`<button type="button" class="btn ghost" data-de="${esc(d.id)}">Edit</button> `:''}${d.active||S.template_live?`<button type="button" class="btn ghost" data-da="${esc(d.id)}" data-v="${d.active?0:1}">${d.active?'Switch off':'Switch on'}</button>`:''}</p>`:''}</li>`}).join('')||'<li class="muted">No deals yet.</li>'}</ul>
  ${ed(S)&&!dEd?'<p><button type="button" class="btn ghost" id="pz-dnew">+ New deal</button></p>':''}${dealForm()}</details>`;
 // ---------- Specials strip ----------
 const specHtml=()=>`<details class="pz-sec"><summary><b>Specials strip</b> <span class="muted">(${spec.length})</span></summary>
  <p class="muted">Up to 12 items or deals shown in a strip at the top of your shop page, with an optional label and dates, so you can set up next week's specials ahead.</p>
  <ul class="pz-spl">${spec.map((x,i)=>`<li data-spi="${i}"><select data-spk aria-label="Item or deal"><optgroup label="Deals">${S.deals.map(d=>`<option value="d:${esc(d.id)}"${x.deal_id===d.id?' selected':''}>${esc(d.name)}${d.active?'':' (off)'}</option>`).join('')}</optgroup><optgroup label="Items">${S.products.filter(p=>p.active||p.id===x.product_id).map(p=>`<option value="p:${esc(p.id)}"${x.product_id===p.id?' selected':''}>${esc(p.name)}</option>`).join('')}</optgroup></select>
   <input data-spl maxlength="60" value="${esc(x.label)}" placeholder="Label, e.g. This week" aria-label="Label">
   <label>From<input type="datetime-local" data-sps value="${esc(toLocal(x.starts_at))}"></label><label>Until<input type="datetime-local" data-spe value="${esc(toLocal(x.ends_at))}"></label>
   <button type="button" class="btn ghost" data-sprm="${i}" aria-label="Remove">Remove</button></li>`).join('')||'<li class="muted">Nothing in the strip yet. Running deals still show on your shop page.</li>'}</ul>
  ${ed(S)?`<p>${spec.length<12?'<button type="button" class="btn ghost" id="pz-spadd">+ Add to the strip</button> ':''}<button type="button" class="btn" id="pz-spsave">Save the strip</button></p>`:''}</details>`;
 // ---------- Insights ----------
 const insHtml=()=>!pizzeria||!canAn?'':`<details class="pz-sec" id="pz-ins"><summary><b>Pizzeria insights</b> <span class="muted">(last 30 days)</span></summary>${!ins?'<p class="muted">Open to load.</p>':ins.error?`<p class="notice err">${esc(ins.error)}</p>`:`
  <div class="pz-ins"><div><h5>Top toppings and extras</h5><ol>${ins.top_options.map(x=>`<li>${esc(x.option)} <small class="muted">${esc(x.group)}</small> · ${x.qty}</li>`).join('')||'<li class="muted">No orders yet</li>'}</ol></div>
  <div><h5>Sizes</h5><ul>${ins.sizes.map(x=>`<li>${esc(x.size)} · ${x.qty}</li>`).join('')||'<li class="muted">No orders yet</li>'}</ul><p><small>Half-and-half toppings: ${ins.halves}</small></p></div>
  <div><h5>What sells</h5><ul><li>Build your own: ${ins.kinds.build_your_own}</li><li>Presets: ${ins.kinds.presets}</li><li>Regular items: ${ins.kinds.regular}</li></ul></div>
  <div><h5>Deals used</h5><ul>${ins.deals.map(x=>`<li>${esc(x.deal)} · ${x.times} time${x.times===1?'':'s'} · saved customers ${xcd(x.saved_xcd)}</li>`).join('')||'<li class="muted">None yet</li>'}</ul></div></div>`}</details>`;
 const draw=()=>{if(!S)return;
  const was=[...el.querySelectorAll('details.pz-sec')].map(x=>x.open);   // keep open sections open after a save
  el.innerHTML=`<h4>${pizzeria?'Pizzeria tools':'Deals and specials'}</h4>${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
   ${!S.template_live?'<p class="notice">Deals, presets and the Pizza Builder setup can be changed while your template is live. You can still switch deals off and use the Sold out buttons.</p>':''}
   ${pizzeria?starterHtml()+presetsHtml()+soldHtml():''}${dealsHtml()}${specHtml()}${insHtml()}${halfHtml()}`;
  if(was.length)el.querySelectorAll('details.pz-sec').forEach((x,i)=>{if(was[i])x.open=true});
  msg=null;wire()};
 const priceDefaults=async()=>{if(!pEd)return;const my=++seq;const r=await sb.rpc('price_configured_item',{p_product:pEd.base,p_selections:pEd.sel,p_note:null});if(my!==seq)return;last=r.error?{ok:false,error:r.error.message}:r.data;const f=el.querySelector('.pz-from');if(f){const byo=last.ok?(last.regular_unit_price_xcd!=null?last.regular_unit_price_xcd:last.unit_price_xcd):null;const custom=pEd&&pEd.price!==''&&pEd.price!=null?Number(pEd.price):null;f.innerHTML=last.ok?`From price (worked out by the server): <b>${xcd(byo)}</b>${custom!=null&&!Number.isNaN(custom)&&custom<Number(byo)?` · saving ${xcd(Number(byo)-custom)}`:''}<br><small>${esc(last.summary||'')}</small>`:`<span class="opterr">${esc(last.error)}</span>`}};
 const loadBase=async()=>{pData=null;const r=await sb.rpc('product_options',{p_product:pEd.base});pData=r.error?null:r.data;if(pData&&C.pzSortGroups)pData.groups=C.pzSortGroups(pData.groups); // v1.36.1 Size, Crust, Cheese, Sauce, Toppings
  if(pData&&!pEd.sel.length)pData.groups.forEach(g=>{const inc=g.options.filter(o=>o.included);
   if(g.max_picks===1&&(g.required||inc.length)&&!g.is_size){const x=inc[0]||g.options[0];if(x)pEd.sel.push({option_id:x.id,placement:'whole'})}
   else if(g.max_picks>1&&g.free_rule==='included')inc.slice(0,g.max_picks).forEach(x=>pEd.sel.push({option_id:x.id,placement:'whole'}))});
  draw();priceDefaults()};
 const readDeal=()=>{const f=el.querySelector('#pz-df');if(!f)return;const v=s=>f.querySelector(s).value;
  dEd.name=v('#pz-dn');dEd.description=v('#pz-dd');dEd.price_xcd=v('#pz-dp');dEd.max_per_order=v('#pz-dm');dEd.extras_included=f.querySelector('#pz-dx').checked;dEd.active=f.querySelector('#pz-da').checked;
  dEd.starts_at=fromLocal(v('#pz-ds'));dEd.ends_at=fromLocal(v('#pz-de'));
  dEd.slots=[...f.querySelectorAll('.pz-slot')].map(x=>({qty:parseInt(x.querySelector('[data-sq]').value)||1,label:x.querySelector('[data-sl]').value.trim(),product_ids:[...x.querySelectorAll('[data-sp]:checked')].map(i=>i.value),size_option_ids:[...x.querySelectorAll('[data-sz]:checked')].map(i=>i.value)}))};
 const readSpec=()=>{el.querySelectorAll('[data-spi]').forEach(li=>{const x=spec[+li.dataset.spi];if(!x)return;const k=li.querySelector('[data-spk]').value;x.product_id=k.startsWith('p:')?k.slice(2):null;x.deal_id=k.startsWith('d:')?k.slice(2):null;
  x.label=li.querySelector('[data-spl]').value;x.starts_at=fromLocal(li.querySelector('[data-sps]').value);x.ends_at=fromLocal(li.querySelector('[data-spe]').value)})};
 const wire=()=>{
  el.querySelectorAll('form.pz-hf').forEach(f=>{const gid=f.dataset.hg,h=hEd[gid];
   const keep=()=>{const m=f.querySelector('[name="hm_'+gid+'"]:checked');if(m)h.mode=m.value;const a=f.querySelector('[data-hpr]');if(a)h.pair_rule=a.value;const b=f.querySelector('[data-hun]');if(b)h.unpaired=b.value;f.querySelectorAll('[data-hc]').forEach(i=>h.custom[i.dataset.hc]=i.value)};
   f.querySelectorAll('input[type=radio],select').forEach(i=>i.onchange=()=>{keep();draw();const d=el.querySelector('#pz-half');if(d)d.open=true;const r=el.querySelector('form.pz-hf[data-hg="'+gid+'"] [name="hm_'+gid+'"]:checked');if(r)r.focus()});
   f.querySelectorAll('[data-hc]').forEach(i=>i.onchange=()=>{keep();const ex=f.querySelector('.pz-hex');const g=halfGroups().find(x=>x.id===gid);if(ex&&g)ex.outerHTML=halfExample(g,h)});
   f.onsubmit=async e=>{e.preventDefault();keep();const p={mode:h.mode,pair_rule:h.pair_rule,unpaired:h.unpaired};if(h.mode==='custom')p.custom=Object.fromEntries(Object.entries(h.custom).map(([k,v])=>[k,v===''?null:v]));
    const r=await run(()=>sb.rpc('vendor_option_half_pricing_save',{p_vendor:vendor.id,p_group:gid,p}),'Half-and-half prices saved. The Pizza Builder and checkout use them now.');if(r){delete hEd[gid];draw()}const d=el.querySelector('#pz-half');if(d)d.open=true}});
  const fs=el.querySelector('#pz-start');if(fs)fs.onsubmit=async e=>{e.preventDefault();await run(()=>sb.rpc('vendor_pizza_starter',{p_vendor:vendor.id,p:{base_price_xcd:fs.querySelector('#pz-base').value,create_product:fs.querySelector('#pz-mk').checked}}),'Pizza Builder ready. Edit the groups and prices in Item options below.',()=>{if(o.onChange)setTimeout(o.onChange,0)})};
  const pn=el.querySelector('#pz-pnew');if(pn)pn.onclick=()=>{pEd={id:null,base:bases()[0].id,name:'',desc:'',mode:'editable',sel:[],price:''};last=null;loadBase()};
  el.querySelectorAll('[data-pe]').forEach(b=>b.onclick=()=>{const p=S.products.find(x=>x.id===b.dataset.pe);const op=OS&&OS.products.find(x=>x.id===p.id);
   pEd={id:p.id,base:bases()[0].id,name:p.name,desc:'',mode:p.preset_mode,sel:((op&&op.preset_defaults)||[]).map(s=>typeof s==='string'?{option_id:s,placement:'whole'}:{option_id:s.option_id,placement:s.placement||'whole'}),price:p.preset_price_xcd!=null&&p.preset_price_xcd!==''?p.preset_price_xcd:''};last=null;loadBase()});
  const pf=el.querySelector('#pz-pf');if(pf){
   pf.querySelector('#pz-px').onclick=()=>{pEd=null;draw()};
   const ppi=pf.querySelector('#pz-pp');if(ppi)ppi.oninput=()=>{keep();priceDefaults()};
   pf.querySelector('#pz-pb').onchange=e=>{pEd.base=e.target.value;pEd.sel=[];loadBase()};
   const keep=()=>{pEd.name=pf.querySelector('#pz-pn').value;pEd.desc=pf.querySelector('#pz-pd').value;pEd.mode=(pf.querySelector('[name="pz-pm"]:checked')||{}).value||'editable';const pp=pf.querySelector('#pz-pp');if(pp)pEd.price=pp.value};
   pf.querySelectorAll('[data-dg]').forEach(i=>i.onchange=()=>{keep();const g=pData.groups.find(x=>x.id===i.dataset.dg),one=g.is_size||g.max_picks===1;
    if(one)pEd.sel=pEd.sel.filter(s=>!g.options.some(x=>x.id===s.option_id)).concat(i.checked?[{option_id:i.value,placement:'whole'}]:[]);
    else if(i.checked)pEd.sel.push({option_id:i.value,placement:'whole'});else pEd.sel=pEd.sel.filter(s=>s.option_id!==i.value);
    draw();priceDefaults()});
   pf.querySelectorAll('[data-dpl]').forEach(s=>s.onchange=()=>{keep();const c=pEd.sel.find(x=>x.option_id===s.dataset.dpl);if(c)c.placement=s.value;draw();priceDefaults()});
   pf.onsubmit=async e=>{e.preventDefault();keep();const r=await run(()=>sb.rpc('vendor_pizza_preset_save',{p_vendor:vendor.id,p:{id:pEd.id,base_product_id:pEd.base,name:pEd.name.trim(),description:pEd.desc.trim(),preset_mode:pEd.mode,defaults:pEd.sel,preset_price_xcd:pEd.price===''||pEd.price==null?null:pEd.price}}),'Preset saved.');if(r){pEd=null;draw();if(o.onChange)o.onChange()}}}
  el.querySelectorAll('[data-so]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('vendor_product_sold_out',{p_vendor:vendor.id,p_product:b.dataset.so,p_sold_out:b.dataset.v==='1'}),b.dataset.v==='1'?'Marked sold out until 4 AM tomorrow.':'On sale again.'));
  const dn=el.querySelector('#pz-dnew');if(dn)dn.onclick=()=>{dEd={id:null,name:'',description:'',price_xcd:'',max_per_order:5,extras_included:false,active:true,slots:[{qty:2,label:'',product_ids:[],size_option_ids:[]}]};draw();el.querySelector('#pz-dn').focus()};
  el.querySelectorAll('[data-de]').forEach(b=>b.onclick=()=>{const d=S.deals.find(x=>x.id===b.dataset.de);dEd=JSON.parse(JSON.stringify(d));dEd.slots=d.slots.map(s=>({qty:s.qty,label:s.custom_label||'',product_ids:s.product_ids.slice(),size_option_ids:(s.size_option_ids||[]).slice()}));draw()});
  el.querySelectorAll('[data-da]').forEach(b=>b.onclick=()=>run(()=>sb.rpc('vendor_deal_set_active',{p_vendor:vendor.id,p_deal:b.dataset.da,p_active:b.dataset.v==='1'}),b.dataset.v==='1'?'Deal switched on.':'Deal switched off.'));
  const df=el.querySelector('#pz-df');if(df){
   df.querySelector('#pz-dx2').onclick=()=>{dEd=null;draw()};
   const sa=df.querySelector('#pz-sadd');if(sa)sa.onclick=()=>{readDeal();dEd.slots.push({qty:1,label:'',product_ids:[],size_option_ids:[]});draw()};
   df.querySelectorAll('[data-srm]').forEach(b=>b.onclick=()=>{readDeal();dEd.slots.splice(+b.dataset.srm,1);draw()});
   df.onsubmit=async e=>{e.preventDefault();readDeal();const p={id:dEd.id,name:dEd.name.trim(),description:dEd.description.trim()||null,price_xcd:dEd.price_xcd,max_per_order:dEd.max_per_order,extras_included:dEd.extras_included,active:dEd.active,starts_at:dEd.starts_at,ends_at:dEd.ends_at,slots:dEd.slots};
    const r=await run(()=>sb.rpc('vendor_deal_save',{p_vendor:vendor.id,p}),'Deal saved.');if(r){dEd=null;draw()}}}
  const spa=el.querySelector('#pz-spadd');if(spa)spa.onclick=()=>{readSpec();const d=S.deals.find(x=>x.active);spec.push(d?{deal_id:d.id,product_id:null,label:'',starts_at:null,ends_at:null}:{product_id:(S.products.find(p=>p.active)||{}).id,deal_id:null,label:'',starts_at:null,ends_at:null});draw();const dt=el.querySelectorAll('.pz-sec')[pizzeria?4:1];if(dt)dt.open=true};
  el.querySelectorAll('[data-sprm]').forEach(b=>b.onclick=()=>{readSpec();spec.splice(+b.dataset.sprm,1);draw();const dt=el.querySelectorAll('.pz-sec')[pizzeria?4:1];if(dt)dt.open=true});
  const sps=el.querySelector('#pz-spsave');if(sps)sps.onclick=async()=>{readSpec();await run(()=>sb.rpc('vendor_specials_save',{p_vendor:vendor.id,p_list:spec.map(x=>({product_id:x.product_id,deal_id:x.deal_id,label:x.label.trim()||null,starts_at:x.starts_at,ends_at:x.ends_at}))}),'Specials strip saved.',()=>{spec=null})};
  const di=el.querySelector('#pz-ins');if(di)di.addEventListener('toggle',async()=>{if(di.open&&!ins){const r=await sb.rpc('vendor_pizzeria_insights',{p_vendor:vendor.id,p_days:30});ins=r.error?{error:r.error.message}:r.data;draw();const d2=el.querySelector('#pz-ins');if(d2)d2.open=true}});
 };
 if(await load())draw();
 return {reload:async()=>{if(await load())draw()}};
}
C.pizzeriaStudio={mount};
})();

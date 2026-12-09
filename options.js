// v1.23 Item options (Storefront templates, Phase 2): the customer's basic configurator.
// CC.opts.open({productId, name, line?, onDone?}) shows a dialog built from product_options: sizes, crusts, toppings, extras,
//   whole / left half / right half for groups that allow halves, free-pick badges, special instructions (when the shop allows them),
//   a quantity and a live price. The price shown comes from price_configured_item (the server); checkout prices every line again.
// CC.opts.shopInfo(sb, vendorId) reads shop_option_products once per shop (which items need choices, their starting price, presets).
// CC.opts.addPreset(product) adds a locked set-menu item in one tap (the server fills in the shop's choices).
// v1.33: open({..., sink, addLabel}) and addPreset(p, q, sink) can write to another line store with addLine/updateLine
//   (the Order Board's table tab uses this); without sink everything goes to the cart as before.
// The full Pizza Builder (a drawn pizza) is Phase 3. Shops without a live template never show options.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const xcd=n=>'EC$'+Number(n||0).toFixed(2);
const notOn=m=>/Could not find the function|schema cache|does not exist/i.test(m||'');
const PL={whole:'Whole',left:'Left half',right:'Right half'};
const shopCache={};
async function shopInfo(sb,vendorId){
 if(!vendorId)return {};if(shopCache[vendorId])return shopCache[vendorId];
 shopCache[vendorId]=(async()=>{try{const r=await sb.rpc('shop_option_products',{p_vendor:vendorId});return r.error||!r.data?{}:r.data}catch(e){return {}}})();
 return shopCache[vendorId]}
async function addPreset(p,q,sink){
 const sb=await C.client();let pr=null;try{const r=await sb.rpc('price_configured_item',{p_product:p.id,p_selections:null,p_note:null});pr=r.data}catch(e){}
 if(!pr||!pr.ok)return {error:{message:(pr&&pr.error)||'This item cannot be added right now.'}};
 return (sink||C.cart).addLine({product_id:p.id,qty:Math.max(1,Math.min(99,q||1)),selections:pr.input||null,summary:pr.summary,unit:pr.unit_price_xcd,regular:pr.regular_unit_price_xcd,name:pr.name||p.name})}
function groupRule(g){
 const parts=[];
 if(g.is_size||g.max_picks===1)parts.push(g.required||g.min_picks>0?'Choose 1':'Optional, choose 1');
 else if(g.min_picks>0)parts.push('Choose '+g.min_picks+(g.max_picks>g.min_picks?' to '+g.max_picks:''));
 else parts.push('Optional, up to '+g.max_picks);
 if(g.free_rule==='included'&&g.options.some(o=>o.included))parts.push('items marked Included are free');
 else if(g.free_picks>0)parts.push(g.free_picks+' free ('+(g.free_rule==='first'?'first chosen':'cheapest')+')');
 if(g.allow_half)parts.push('whole or half');
 return parts.join(' · ')}
async function open(o){
 const sb=await C.client();if(!sb)return;
 let d=document.getElementById('opt-dlg');if(d)d.remove();
 d=document.createElement('dialog');d.id='opt-dlg';d.className='optdlg';d.setAttribute('aria-labelledby','opt-h');
 d.innerHTML='<div class="optin"><p class="muted">Loading choices…</p></div>';document.body.appendChild(d);
 if(d.showModal)d.showModal();else d.setAttribute('open','');
 const close=()=>{try{d.close()}catch(e){}d.remove()};
 d.addEventListener('cancel',e=>{e.preventDefault();close()});
 let r;try{r=await sb.rpc('product_options',{p_product:o.productId})}catch(e){r={error:e}}
 if(r.error||!r.data){d.querySelector('.optin').innerHTML='<div class="notice err">'+esc(notOn(r.error&&r.error.message)?'Item options are not switched on yet.':((r.error&&r.error.message)||'Could not load the choices.'))+'</div><p><button type="button" class="btn ghost" data-x>Close</button></p>';d.querySelector('[data-x]').onclick=close;return}
 const P=r.data,locked=P.preset_mode==='locked',edit=!!o.line;
 if(P.template==='pizzeria'&&C.pzSortGroups)P.groups=C.pzSortGroups(P.groups); // v1.36.1 Size, Crust, Cheese, Sauce, Toppings
 const start=edit?(o.line.selections||P.defaults||[]):(P.defaults||[]);
 const pick={};P.groups.forEach(g=>pick[g.id]=[]);
 const gOf={};P.groups.forEach(g=>g.options.forEach(x=>gOf[x.id]=g));
 (start||[]).forEach(s=>{const id=typeof s==='string'?s:s&&s.option_id,g=gOf[id];if(g)pick[g.id].push({option_id:id,placement:(s&&s.placement)||'whole'})});
 let qty=edit?o.line.qty:1,note=edit?(o.line.note||''):'',last=null,seq=0;
 const sel=()=>P.groups.flatMap(g=>pick[g.id]);
 const sizeOpt=()=>{const g=P.groups.find(x=>x.is_size);return g&&pick[g.id][0]?pick[g.id][0].option_id:null};
 const optPrice=(g,x)=>{const s=sizeOpt();return g.price_mode==='per_size'&&s&&x.size_prices&&x.size_prices[s]!=null?Number(x.size_prices[s]):Number(x.price_xcd)};
 const draw=()=>{
  const freeMark={};((last&&last.ok&&last.selections)||[]).forEach(s=>{if(s.free)freeMark[s.option_id]=1});
  const gHtml=g=>{const one=g.is_size||g.max_picks===1,cur=pick[g.id];
   return `<fieldset class="optg" data-g="${esc(g.id)}"${locked?' disabled':''}><legend><b>${esc(g.name)}</b>${g.required||g.min_picks>0?' <span class="optreq">Required</span>':''}<small>${esc(groupRule(g))}</small></legend>
    <ul class="optlist">${g.options.map(x=>{const on=cur.find(c=>c.option_id===x.id),pr=optPrice(g,x);
     return `<li class="opti${on?' on':''}${x.sold_out?' out':''}"><label><input type="${one?'radio':'checkbox'}" name="g_${esc(g.id)}" value="${esc(x.id)}"${on?' checked':''}${x.sold_out?' disabled':''}>
      <span class="optn">${esc(x.name)}${x.tags&&x.tags.length&&C.restaurant?' <span class="rs-diet">'+C.restaurant.dietHtml(x.tags)+'</span>':''}${x.included&&g.free_rule==='included'?' <span class="optfree">Included</span>':''}${on&&freeMark[x.id]&&!(x.included&&g.free_rule==='included')?' <span class="optfree">Free</span>':''}</span>
      <span class="optp">${x.sold_out?'Currently unavailable':pr>0?'+'+xcd(pr):''}</span></label>
      ${g.allow_half&&on?`<div class="opthalf" role="group" aria-label="Where on the item: ${esc(x.name)}">${['left','whole','right'].map(pl=>`<button type="button" data-half="${esc(x.id)}" data-pl="${pl}" class="${on.placement===pl?'on':''}" aria-pressed="${on.placement===pl}">${PL[pl]}</button>`).join('')}</div>`:''}</li>`}).join('')}</ul></fieldset>`};
  const err=last&&!last.ok?last.error:'';const ae=document.activeElement,fNote=ae&&ae.id==='opt-note',fid=ae&&ae.closest&&ae.closest('#opt-dlg')&&ae.matches('input')?ae.value+'|'+ae.name:null;
  d.querySelector('.optin').innerHTML=`<div class="opthead"><h2 id="opt-h">${esc(P.name)}</h2><button type="button" class="optx" data-x aria-label="Close">✕</button></div>
   ${P.description?`<p class="muted">${esc(P.description)}</p>`:''}
   ${!P.orderable?`<div class="notice err" role="alert">${esc(P.reason||'This item cannot be ordered right now.')}</div>`:''}
   ${locked?`<p class="notice">Set menu: the shop has chosen everything for this item.${P.start_summary?' <b>'+esc(P.start_summary)+'</b>':''}</p>`:''}
   ${locked?'':P.groups.map(gHtml).join('')}
   ${P.line_note_enabled?`<label class="optnote">Special instructions (optional)<textarea id="opt-note" rows="2" maxlength="200" placeholder="e.g. well done, no onions">${esc(note)}</textarea><small><span id="opt-nc">${note.length}</span>/200</small></label>`:''}
   <div class="optfoot"><div class="ci-qty" role="group" aria-label="Quantity"><button type="button" data-q="-1" aria-label="One less"${qty<=1?' disabled':''}>−</button><input id="opt-q" type="number" min="1" max="99" value="${qty}" aria-label="Quantity"><button type="button" data-q="1" aria-label="One more"${qty>=99?' disabled':''}>+</button></div>
    <div class="optsum" aria-live="polite">${last&&last.ok?`<b>${xcd(Number(last.unit_price_xcd)*qty)}</b><small>${qty>1?qty+' × '+xcd(last.unit_price_xcd)+' · ':''}${esc(last.summary||'')}</small>`:err?`<span class="opterr">${esc(err)}</span>`:'<small>Working out the price…</small>'}</div></div>
   <button type="button" class="btn optgo" id="opt-go"${!P.orderable||!(last&&last.ok)?' disabled':''}>${edit?'Update item':(o.addLabel||'Add to cart')}${last&&last.ok?' · '+xcd(Number(last.unit_price_xcd)*qty):''}</button>
   <p class="opt-msg notice err" role="alert" hidden></p>`;
  wire();
  if(fNote){const n2=d.querySelector('#opt-note');if(n2){n2.focus();n2.setSelectionRange(n2.value.length,n2.value.length)}}
  else if(fid){const [v,nm]=fid.split('|');const i2=[...d.querySelectorAll('.optg input')].find(x=>x.value===v&&x.name===nm);if(i2)i2.focus()}};
 const price=async()=>{const my=++seq;let pr;try{pr=await sb.rpc('price_configured_item',{p_product:P.product_id,p_selections:locked?null:sel(),p_note:note||null})}catch(e){pr={error:e}}
  if(my!==seq)return;last=pr.error?{ok:false,error:notOn(pr.error.message)?'Item options are not switched on yet.':pr.error.message}:pr.data;draw()};
 let t=null;const reprice=()=>{clearTimeout(t);t=setTimeout(price,150)};
 const wire=()=>{
  d.querySelectorAll('[data-x]').forEach(b=>b.onclick=close);
  d.querySelectorAll('.optg input').forEach(i=>i.onchange=()=>{const g=P.groups.find(x=>x.id===i.closest('.optg').dataset.g),one=g.is_size||g.max_picks===1;
   if(one)pick[g.id]=i.checked?[{option_id:i.value,placement:'whole'}]:[];
   else if(i.checked){if(pick[g.id].length>=g.max_picks){i.checked=false;const m=d.querySelector('.opt-msg');m.textContent='You can choose up to '+g.max_picks+' from '+g.name+'.';m.hidden=false;return}pick[g.id].push({option_id:i.value,placement:'whole'})}
   else pick[g.id]=pick[g.id].filter(c=>c.option_id!==i.value);
   draw();reprice()});
  d.querySelectorAll('[data-half]').forEach(b=>b.onclick=()=>{const g=gOf[b.dataset.half],c=g&&pick[g.id].find(x=>x.option_id===b.dataset.half);if(c){c.placement=b.dataset.pl;draw();reprice()}});
  d.querySelectorAll('[data-q]').forEach(b=>b.onclick=()=>{qty=Math.max(1,Math.min(99,qty+ +b.dataset.q));draw()});
  const qi=d.querySelector('#opt-q');if(qi)qi.onchange=()=>{qty=Math.max(1,Math.min(99,parseInt(qi.value)||1));draw()};
  const nt=d.querySelector('#opt-note');if(nt){nt.oninput=()=>{note=nt.value.slice(0,200);d.querySelector('#opt-nc').textContent=note.length;reprice()};}
  const go=d.querySelector('#opt-go');if(go)go.onclick=async()=>{go.disabled=true;
   const s=locked?(last.input||null):sel(),meta={summary:last.summary,unit:last.unit_price_xcd,regular:last.regular_unit_price_xcd};
   const K=o.sink||C.cart;const res=edit?await K.updateLine(o.line.lid,qty,s,note.trim(),meta):await K.addLine({product_id:P.product_id,qty,selections:s,note:note.trim(),summary:last.summary,unit:last.unit_price_xcd,regular:last.regular_unit_price_xcd,name:P.name});
   if(res&&res.error){const m=d.querySelector('.opt-msg');m.textContent=String(res.error.message||'Could not add this item.');m.hidden=false;go.disabled=false;return}
   close();if(o.onDone)o.onDone({qty,summary:last.summary,edit})}};
 draw();price();
 return d}
// order displays (receipts, vendor orders, printable orders): "Size: Large · Toppings: Ham; Left: Olives" plus the note
const lineHtml=it=>C.optLine?C.optLine(it):'';
C.opts={open,shopInfo,addPreset,lineHtml,groupRule};
})();

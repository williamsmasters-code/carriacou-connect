// v1.24 Pizzeria (Storefront templates, Phase 3): the customer's Pizza Builder.
// CC.pizza.open({productId, line?, onDone?}) shows a step-by-step builder, one step per option group (Size, Crust, Sauce, Cheese,
//   Toppings...), then a Review step with special instructions and the quantity. On larger screens a drawn pizza shows the size and
//   each topping on the whole pizza or on the left or right half; on phones it is a simple list. A topping on one half costs the same
//   as on the whole pizza, and the builder says so. The price shown always comes from the server (price_configured_item); checkout
//   prices every line again and works out any deal.
// CC.opts.open is wrapped: an item of a live Pizzeria shop that has a size group or half-and-half toppings opens the Pizza Builder;
//   anything else (and a locked set pizza) keeps the v1.23 configurator. If pizza_builder is not installed, nothing changes.
(function(){
const C=window.CC||(window.CC={});
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const xcd=n=>'EC$'+Number(n||0).toFixed(2);
const PL={whole:'Whole',left:'Left half',right:'Right half'};
const HALF_NOTE='A topping on one half costs the same as on the whole pizza.';
// v1.27: the shop chooses how half toppings are priced (full, half, paired halves or its own half prices). The note says which;
//   the per-half charges shown come from the server's own pricing of this pizza.
const halfNote=g=>{const m=g.half_mode||'half';
 if(m==='half')return 'A topping on one half costs half its price.';
 if(m==='custom')return 'Each topping has its own half price (shown as ½).';
 if(m==='paired')return `Halves are paired: a topping on the left and a different one on the right are charged as one topping, at the ${g.half_pair_rule==='lesser'?'cheaper':'dearer'} of the two prices. A half with no partner costs ${g.half_unpaired==='full'?'its full price':'half its price'}.`;
 return HALF_NOTE};
const halfOf=(g,x,p)=>{const m=g.half_mode||'half';if(m==='half')return Math.round(p*50)/100;if(m==='custom')return x.half_price_xcd!=null?Number(x.half_price_xcd):Math.round(p*50)/100;return null};
function halfBreak(last,g){const s=((last&&last.ok&&last.selections)||[]).filter(x=>x.group_id===g.id&&x.placement!=='whole');if(!s.length)return '';
 return `<ul class="pz-hb" aria-label="Half topping prices">${s.map(x=>`<li><span>${esc(PL[x.placement])}: ${esc(x.option)}</span><b>${x.free?'Free':x.paired_with?(Number(x.price_xcd)>0?xcd(x.price_xcd)+' <small>pair with '+esc(x.paired_with)+'</small>':'<small>in the pair</small>'):xcd(x.price_xcd)}</b></li>`).join('')}</ul>`}
const fits=P=>P&&P.template==='pizzeria'&&P.preset_mode!=='locked'&&(P.groups||[]).some(g=>g.is_size||g.allow_half);
// topping colours for the drawing (stable per name)
const PAL=['#b3261e','#e07a1f','#3d7a2a','#6b3f1d','#2f2f2f','#c9a227','#8e3b8e','#1f6f8b','#d94f70','#557a00','#a0522d','#4a4a8a'];
const col=s=>{let h=0;for(const c of String(s))h=(h*33+c.charCodeAt(0))>>>0;return PAL[h%PAL.length]};
const sauceCol=n=>/bbq|barbe/i.test(n||'')?'#7a3b12':/white|garlic|alfredo|cream/i.test(n||'')?'#f3e6c4':/pesto|green/i.test(n||'')?'#5e8c31':'#c8412b';
// spots for one topping on one half (deterministic, spread out)
function spots(name,half,k,r){const out=[];let h=0;for(const c of String(name))h=(h*131+c.charCodeAt(0))>>>0;
 const n=6;for(let i=0;i<n;i++){const a=((h%360)+i*(360/n)+k*23)*Math.PI/180,rr=r*(0.25+((h>>(i%16))%60)/100*0.95);
  let x=Math.cos(a)*rr,y=Math.sin(a)*rr;if(half==='left')x=-Math.abs(x)-3;if(half==='right')x=Math.abs(x)+3;out.push([x,y])}return out}
function drawPizza(P,pick){
 const sizeG=P.groups.find(g=>g.is_size),sizes=sizeG?sizeG.options:[],cur=sizeG&&pick[sizeG.id][0]?sizes.findIndex(x=>x.id===pick[sizeG.id][0].option_id):-1;
 const R=cur<0?78:Math.round(62+(cur/(Math.max(1,sizes.length-1)))*30);
 const name=id=>{for(const g of P.groups){const x=g.options.find(o=>o.id===id);if(x)return x.name}return ''};
 const sauceG=P.groups.find(g=>/sauce/i.test(g.name)),sauce=sauceG&&pick[sauceG.id][0]?name(pick[sauceG.id][0].option_id):'';
 const cheeseG=P.groups.find(g=>/cheese/i.test(g.name)),cheese=cheeseG?pick[cheeseG.id].length>0:true;
 const crustG=P.groups.find(g=>/crust|base|dough/i.test(g.name)),crust=crustG&&pick[crustG.id][0]?name(pick[crustG.id][0].option_id):'';
 const cw=/thick|stuffed|pan|deep/i.test(crust)?11:/thin/i.test(crust)?5:8;
 let dots='',k=0;P.groups.filter(g=>g.allow_half||(!g.is_size&&g!==sauceG&&g!==cheeseG&&g!==crustG&&g.max_picks>1)).forEach(g=>pick[g.id].forEach(s=>{const nm=name(s.option_id),c=col(nm);
  spots(nm,s.placement,k++,R-cw-8).forEach(([x,y])=>{dots+=`<circle cx="${(x).toFixed(1)}" cy="${(y).toFixed(1)}" r="5.2" fill="${c}" stroke="#0003" stroke-width="1"/>`})}));
 return `<svg class="pz-svg" viewBox="-100 -100 200 214" role="img" aria-label="Your pizza${crust?', '+esc(crust)+' crust':''}">
  <circle r="${R}" fill="#e9b872" stroke="#b9823f" stroke-width="2"/>
  <circle r="${R-cw}" fill="${sauceCol(sauce)}"/>
  ${cheese?`<circle r="${R-cw-3}" fill="#f7dc8a" opacity=".85"/>`:''}
  ${dots}
  <line x1="0" y1="${-R-6}" x2="0" y2="${R+6}" stroke="#04202c" stroke-width="1.4" stroke-dasharray="4 4" opacity=".55"/>
  <text x="${-R/2}" y="${R+16}" text-anchor="middle" font-size="10" fill="#04202c">Left</text><text x="${R/2}" y="${R+16}" text-anchor="middle" font-size="10" fill="#04202c">Right</text></svg>`}
function listHtml(P,pick){
 const name=id=>{for(const g of P.groups){const x=g.options.find(o=>o.id===id);if(x)return x.name}return ''};
 return P.groups.map(g=>{const c=pick[g.id];if(!c.length)return '';
  if(!g.allow_half)return `<li><b>${esc(g.name)}:</b> ${c.map(s=>esc(name(s.option_id))).join(', ')}</li>`;
  return ['whole','left','right'].map(pl=>{const x=c.filter(s=>s.placement===pl);return x.length?`<li><b>${esc(g.name)} (${PL[pl].toLowerCase()}):</b> ${x.map(s=>`<span class="pz-dot" style="background:${col(name(s.option_id))}"></span>${esc(name(s.option_id))}`).join(', ')}</li>`:''}).join('')}).join('')}
async function build(o,P,sb){
 let d=document.getElementById('opt-dlg');if(d)d.remove();
 d=document.createElement('dialog');d.id='opt-dlg';d.className='optdlg pzdlg';d.setAttribute('aria-labelledby','pz-h');document.body.appendChild(d);
 if(d.showModal)d.showModal();else d.setAttribute('open','');
 const close=()=>{try{d.close()}catch(e){}d.remove()};d.addEventListener('cancel',e=>{e.preventDefault();close()});
 const edit=!!o.line,start=edit?(o.line.selections||P.defaults||[]):(P.defaults||[]);
 const pick={};P.groups.forEach(g=>pick[g.id]=[]);const gOf={};P.groups.forEach(g=>g.options.forEach(x=>gOf[x.id]=g));
 (start||[]).forEach(s=>{const id=typeof s==='string'?s:s&&s.option_id,g=gOf[id];if(g)pick[g.id].push({option_id:id,placement:(s&&s.placement)||'whole'})});
 // nothing chosen yet: start with the options the shop marked Included (e.g. Classic crust, Tomato sauce, Mozzarella); one per single-choice group
 if(!edit&&!(start||[]).length)P.groups.forEach(g=>{if(g.is_size)return;const inc=g.options.filter(x=>x.included&&!x.sold_out);if(!inc.length)return;
  if(g.max_picks===1){if(g.required||g.free_rule==='included')pick[g.id]=[{option_id:inc[0].id,placement:'whole'}]}
  else if(g.free_rule==='included')pick[g.id]=inc.slice(0,g.max_picks).map(x=>({option_id:x.id,placement:'whole'}))});
 let step=0,qty=edit?o.line.qty:1,note=edit?(o.line.note||''):'',last=null,seq=0,msg='';
 const steps=P.groups.map(g=>({g})).concat([{review:true}]);
 const sel=()=>P.groups.flatMap(g=>pick[g.id]);
 const sizeOpt=()=>{const g=P.groups.find(x=>x.is_size);return g&&pick[g.id][0]?pick[g.id][0].option_id:null};
 const optPrice=(g,x)=>{const s=sizeOpt();return g.price_mode==='per_size'&&s&&x.size_prices&&x.size_prices[s]!=null?Number(x.size_prices[s]):Number(x.price_xcd)};
 const done=g=>{const n=pick[g.id].length;return n>=(g.required?Math.max(1,g.min_picks):(n?g.min_picks:0))&&n<=g.max_picks};
 const rule=g=>C.opts&&C.opts.groupRule?C.opts.groupRule(g):'';
 const draw=()=>{
  const S=steps[step],freeMark={};((last&&last.ok&&last.selections)||[]).forEach(s=>{if(s.free)freeMark[s.option_id]=1});
  const stepNav=`<ol class="pz-steps" aria-label="Steps">${steps.map((s,i)=>`<li><button type="button" data-step="${i}" class="${i===step?'on':''}${!s.review&&done(s.g)?' ok':''}"${i===step?' aria-current="step"':''}>${esc(s.review?'Review':s.g.name)}${!s.review&&(s.g.required||s.g.min_picks>0)&&!done(s.g)?' <span aria-hidden="true">•</span>':''}</button></li>`).join('')}</ol>`;
  let body='';
  if(!S.review){const g=S.g,one=g.is_size||g.max_picks===1,cur=pick[g.id];
   body=`<fieldset class="pz-g" data-g="${esc(g.id)}"><legend><b>${esc(g.name)}</b>${g.required||g.min_picks>0?' <span class="optreq">Required</span>':''}<small>${esc(rule(g))}</small></legend>
    ${g.allow_half?`<p class="pz-halfnote">🍕 Put each topping on the whole pizza or on one half. ${esc(halfNote(g))}</p>${halfBreak(last,g)}`:''}
    <ul class="pz-opts">${g.options.map(x=>{const on=cur.find(c=>c.option_id===x.id),p=optPrice(g,x);
     return `<li class="pz-o${on?' on':''}${x.sold_out?' out':''}"><label><input type="${one?'radio':'checkbox'}" name="pz_${esc(g.id)}" value="${esc(x.id)}"${on?' checked':''}${x.sold_out?' disabled':''}>
      ${g.allow_half?`<span class="pz-dot" style="background:${col(x.name)}" aria-hidden="true"></span>`:''}<span class="optn">${esc(x.name)}${x.included&&g.free_rule==='included'?' <span class="optfree">Included</span>':''}${on&&freeMark[x.id]&&!(x.included&&g.free_rule==='included')?' <span class="optfree">Free</span>':''}</span>
      <span class="optp">${x.sold_out?'Currently unavailable':p>0?'+'+xcd(p)+(g.allow_half&&halfOf(g,x,p)!=null?' <small>½ '+xcd(halfOf(g,x,p))+'</small>':''):''}</span></label>
      ${g.allow_half&&on?`<div class="opthalf" role="group" aria-label="Where: ${esc(x.name)}">${['left','whole','right'].map(pl=>`<button type="button" data-half="${esc(x.id)}" data-pl="${pl}" class="${on.placement===pl?'on':''}" aria-pressed="${on.placement===pl}">${PL[pl]}</button>`).join('')}</div>`:''}</li>`}).join('')}</ul></fieldset>`}
  else body=`<div class="pz-review"><h3>Your pizza</h3><ul class="pz-list">${listHtml(P,pick)||'<li class="muted">Nothing chosen yet.</li>'}</ul>${P.groups.filter(g=>g.allow_half).map(g=>halfBreak(last,g)?`<p class="pz-halfnote"><b>${esc(g.name)} on halves:</b> ${esc(halfNote(g))}</p>${halfBreak(last,g)}`:'').join('')}
    ${P.line_note_enabled?`<label class="optnote">Special instructions (optional)<textarea id="opt-note" rows="2" maxlength="200" placeholder="e.g. well done, cut in squares">${esc(note)}</textarea><small><span id="opt-nc">${note.length}</span>/200</small></label>`:''}
    <div class="ci-qty" role="group" aria-label="Quantity"><button type="button" data-q="-1" aria-label="One less"${qty<=1?' disabled':''}>−</button><input id="opt-q" type="number" min="1" max="99" value="${qty}" aria-label="Quantity"><button type="button" data-q="1" aria-label="One more"${qty>=99?' disabled':''}>+</button></div></div>`;
  const err=last&&!last.ok?last.error:'';
  const ae=document.activeElement,fNote=ae&&ae.id==='opt-note';
  d.innerHTML=`<div class="optin pzin"><div class="opthead"><h2 id="pz-h">${esc(P.name)}</h2><button type="button" class="optx" data-x aria-label="Close">✕</button></div>
   ${!P.orderable?`<div class="notice err" role="alert">${esc(P.reason||'This item cannot be ordered right now.')}</div>`:''}
   ${stepNav}
   <div class="pz-body"><div class="pz-art" aria-hidden="false">${drawPizza(P,pick)}<ul class="pz-legend">${listHtml(P,pick)}</ul></div><div class="pz-main">${body}</div></div>
   <div class="pz-phone"><ul class="pz-list">${listHtml(P,pick)}</ul></div>
   <div class="optfoot pz-foot"><div class="optsum" aria-live="polite">${last&&last.ok?`<b>${xcd(Number(last.unit_price_xcd)*qty)}</b><small>${qty>1?qty+' × '+xcd(last.unit_price_xcd):'Price worked out by the shop\'s rules'}</small>`:err?`<span class="opterr">${esc(err)}</span>`:'<small>Working out the price…</small>'}</div>
    <div class="pz-nav">${step>0?'<button type="button" class="btn ghost" data-prev>Back</button>':''}${S.review?`<button type="button" class="btn optgo" id="opt-go"${!P.orderable||!(last&&last.ok)?' disabled':''}>${edit?'Update pizza':o.addLabel?esc(o.addLabel):'Add to cart'}${last&&last.ok?' · '+xcd(Number(last.unit_price_xcd)*qty):''}</button>`:`<button type="button" class="btn" data-next>${step===steps.length-2?'Review':'Next'}</button>`}</div></div>
   <p class="opt-msg notice err" role="alert"${msg?'':' hidden'}>${esc(msg)}</p></div>`;
  msg='';wire();
  if(fNote){const n2=d.querySelector('#opt-note');if(n2){n2.focus();n2.setSelectionRange(n2.value.length,n2.value.length)}}};
 const price=async()=>{const my=++seq;let pr;try{pr=await sb.rpc('price_configured_item',{p_product:P.product_id,p_selections:sel(),p_note:note||null})}catch(e){pr={error:e}}
  if(my!==seq)return;last=pr.error?{ok:false,error:pr.error.message}:pr.data;draw()};
 let t=null;const reprice=()=>{clearTimeout(t);t=setTimeout(price,150)};
 const wire=()=>{
  d.querySelectorAll('[data-x]').forEach(b=>b.onclick=close);
  d.querySelectorAll('[data-step]').forEach(b=>b.onclick=()=>{step=+b.dataset.step;draw()});
  const pv=d.querySelector('[data-prev]');if(pv)pv.onclick=()=>{step=Math.max(0,step-1);draw()};
  const nx=d.querySelector('[data-next]');if(nx)nx.onclick=()=>{const g=steps[step].g;if(g&&!done(g)&&(g.required||pick[g.id].length)){msg=g.max_picks===1?'Choose a '+g.name.toLowerCase()+' to go on.':'Choose at least '+Math.max(1,g.min_picks)+' from '+g.name+'.';draw();return}step=Math.min(steps.length-1,step+1);draw()};
  d.querySelectorAll('.pz-g input').forEach(i=>i.onchange=()=>{const g=P.groups.find(x=>x.id===i.closest('.pz-g').dataset.g),one=g.is_size||g.max_picks===1;
   if(one)pick[g.id]=i.checked?[{option_id:i.value,placement:'whole'}]:[];
   else if(i.checked){if(pick[g.id].length>=g.max_picks){i.checked=false;msg='You can choose up to '+g.max_picks+' from '+g.name+'.';draw();return}pick[g.id].push({option_id:i.value,placement:'whole'})}
   else pick[g.id]=pick[g.id].filter(c=>c.option_id!==i.value);
   draw();reprice()});
  d.querySelectorAll('[data-half]').forEach(b=>b.onclick=()=>{const g=gOf[b.dataset.half],c=g&&pick[g.id].find(x=>x.option_id===b.dataset.half);if(c){c.placement=b.dataset.pl;draw();reprice()}});
  d.querySelectorAll('[data-q]').forEach(b=>b.onclick=()=>{qty=Math.max(1,Math.min(99,qty+ +b.dataset.q));draw()});
  const qi=d.querySelector('#opt-q');if(qi)qi.onchange=()=>{qty=Math.max(1,Math.min(99,parseInt(qi.value)||1));draw()};
  const nt=d.querySelector('#opt-note');if(nt)nt.oninput=()=>{note=nt.value.slice(0,200);d.querySelector('#opt-nc').textContent=note.length;reprice()};
  const go=d.querySelector('#opt-go');if(go)go.onclick=async()=>{go.disabled=true;const s=sel(),meta={summary:last.summary,unit:last.unit_price_xcd,regular:last.regular_unit_price_xcd};
   const K=o.sink||C.cart;const res=edit?await K.updateLine(o.line.lid,qty,s,note.trim(),meta):await K.addLine({product_id:P.product_id,qty,selections:s,note:note.trim(),summary:last.summary,unit:last.unit_price_xcd,regular:last.regular_unit_price_xcd,name:P.name});
   if(res&&res.error){msg=String(res.error.message||'Could not add this pizza.');draw();return}
   close();if(o.onDone)o.onDone({qty,summary:last.summary,edit})}};
 draw();price();return d}
async function open(o){const sb=await C.client();if(!sb)return;let r;try{r=await sb.rpc('pizza_builder',{p_product:o.productId})}catch(e){r={error:e}}
 if(r&&!r.error&&fits(r.data))return build(o,r.data,sb);
 return C.opts&&C.opts._open0?C.opts._open0(o):null}
if(C.opts&&!C.opts._open0){C.opts._open0=C.opts.open;C.opts.open=open}
C.pizza={open,fits,drawPizza,HALF_NOTE,halfNote};
})();

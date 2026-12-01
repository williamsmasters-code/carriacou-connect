// v1.26 Storefront look (Phase D): colour themes, fonts and layouts per storefront. Themes and layouts ONLY: there is no vendor HTML
// or CSS anywhere. A look is a few keys from fixed lists plus two optional #rrggbb colours; this file turns them into CSS classes
// (lk-*) and CSS variables (--lk-*) set with style.setProperty after a hex check. Nothing a vendor types is ever written as code.
// Public: CC.look.apply(el, look, {kind:'standard'|'template'}) · clear(el) · adjustInfo(info, look) · photos(look)
//         contrast(accent, background) · resolve(look) · editor(el, {sb, vendor, storefront, products, canEdit, onSaved})
// The same themes and contrast rules are in supabase/storefront_looks.sql; the database refuses a look that fails them.
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const HEX=/^#[0-9a-f]{6}$/i,URL_OK=u=>typeof u==='string'&&/^https:\/\/[^\s<>"'()\\]+$/.test(u)&&u.length<=500;
const THEMES={classic:{label:'Classic',note:'as your shop looks today'},
 ocean:{label:'Ocean',accent:'#075985',background:'#f0f9ff'},lagoon:{label:'Lagoon',accent:'#0e7490',background:'#ecfeff'},
 sunset:{label:'Sunset',accent:'#9a3412',background:'#fff7ed'},spice:{label:'Spice',accent:'#991b1b',background:'#fef2f2'},
 forest:{label:'Forest',accent:'#166534',background:'#f0fdf4'},sand:{label:'Sand',accent:'#854d0e',background:'#fefce8'},
 midnight:{label:'Midnight',accent:'#fbbf24',background:'#0f172a',note:'dark'},mono:{label:'High contrast',accent:'#000000',background:'#ffffff'},
 custom:{label:'Custom colours',note:'pick your own'}};
const FONTS={site:'Site fonts',sans:'Modern sans',serif:'Classic serif',rounded:'Friendly',elegant:'Elegant',mono:'Typewriter'};
const LAYOUTS={auto:'Automatic (as now)',grid:'Photo grid',list:'List',feature:'Large photos',compact:'Compact'};
const LAYOUT_NOTE={auto:'Standard pages show a photo grid; templates keep their own design.',grid:'Photo cards in rows.',list:'One item per row with a small photo.',feature:'Big photos, two per row (the first is extra large on standard pages).',compact:'Small cards, many per row, no descriptions.'};
// a safe palette (each accent passes on white, each background passes with dark text)
const ACCENTS=['#075985','#0e7490','#166534','#854d0e','#9a3412','#991b1b','#9d174d','#6b21a8','#3730a3','#1f2937','#000000','#fbbf24'];
const BACKS=['#ffffff','#f8fafc','#f0f9ff','#ecfeff','#f0fdf4','#fefce8','#fff7ed','#fef2f2','#fdf4ff','#f5f5f4','#0f172a','#111827'];
const NEED={text:7,button:4.5,accent:3};
// ---------- contrast (WCAG 2) ----------
const lin=c=>c<=0.03928?c/12.92:Math.pow((c+0.055)/1.055,2.4);
const lum=h=>{const n=parseInt(h.slice(1),16);return 0.2126*lin((n>>16&255)/255)+0.7152*lin((n>>8&255)/255)+0.0722*lin((n&255)/255)};
const ratio=(a,b)=>{const x=lum(a),y=lum(b);return Math.round((Math.max(x,y)+0.05)/(Math.min(x,y)+0.05)*100)/100};
const on=h=>ratio('#111111',h)>=ratio('#ffffff',h)?'#111111':'#ffffff';
function contrast(a,b){a=String(a||'').toLowerCase();b=String(b||'').toLowerCase();
 if(!HEX.test(a)||!HEX.test(b))return {ok:false,bad:true,problems:['Colours must look like #1a7f8e (a # and six of 0-9 or a-f).']};
 const t=ratio(on(b),b),bt=ratio(on(a),a),ac=ratio(a,b),problems=[];
 if(t<NEED.text)problems.push('Text would be hard to read on this background ('+t+':1, needs at least 7:1). Pick a lighter or darker background.');
 if(bt<NEED.button)problems.push('Button text would be hard to read on this accent colour ('+bt+':1, needs at least 4.5:1). Pick a lighter or darker accent.');
 if(ac<NEED.accent)problems.push('The accent colour does not stand out from the background ('+ac+':1, needs at least 3:1).');
 return {ok:!problems.length,text:t,button:bt,accent:ac,textColor:on(b),buttonText:on(a),problems}}
const mix=(a,b,w)=>{const p=h=>[1,3,5].map(i=>parseInt(h.substr(i,2),16)),x=p(a),y=p(b);return '#'+x.map((v,i)=>Math.round(v*(1-w)+y[i]*w).toString(16).padStart(2,'0')).join('')};
// the colours a look uses, or null for Classic (also null if anything is off: then the page just looks as it did)
function resolve(look){if(!look||!THEMES[look.theme]||look.theme==='classic')return null;
 const T=THEMES[look.theme],a=String(look.theme==='custom'?look.accent:T.accent||'').toLowerCase(),b=String(look.theme==='custom'?look.background:T.background||'').toLowerCase();
 const ct=contrast(a,b);if(!ct.ok)return null;
 const dark=lum(b)<0.18,surface=dark?mix(b,'#ffffff',0.08):'#ffffff';let muted=mix(ct.textColor,b,0.22);if(ratio(muted,surface)<4.5||ratio(muted,b)<4.5)muted=ct.textColor;
 return {accent:a,background:b,text:ct.textColor,onAccent:ct.buttonText,surface,muted,line:mix(ct.textColor,b,0.8),dark}}
const VARS=['--lk-bg','--lk-text','--lk-accent','--lk-on-accent','--lk-surface','--lk-muted','--lk-line'];
function clear(el){if(!el)return;[...el.classList].filter(c=>/^lk(-|[hbl]-|$)/.test(c)).forEach(c=>el.classList.remove(c));VARS.forEach(v=>el.style.removeProperty(v));
 el.querySelectorAll(':scope>.lk-banner,.lk-tag').forEach(x=>x.remove());el.querySelectorAll('.sf').forEach(x=>{if(x.dataset.lkAccent){x.style.setProperty('--sf-accent',x.dataset.lkAccent);delete x.dataset.lkAccent}})}
function apply(el,look,o){o=o||{};clear(el);if(!el||!look)return;
 el.classList.add('lk');
 if(FONTS[look.heading_font]&&look.heading_font!=='site')el.classList.add('lkh-'+look.heading_font);
 if(FONTS[look.body_font]&&look.body_font!=='site')el.classList.add('lkb-'+look.body_font);
 if(LAYOUTS[look.layout]&&look.layout!=='auto')el.classList.add('lkl-'+look.layout);
 if(look.show_banner===false)el.classList.add('lk-nobanner');
 const R=resolve(look);
 if(R){el.classList.add('lk-themed');if(R.dark)el.classList.add('lk-dark');
  const set=(k,v)=>{if(HEX.test(v))el.style.setProperty(k,v)};
  set('--lk-bg',R.background);set('--lk-text',R.text);set('--lk-accent',R.accent);set('--lk-on-accent',R.onAccent);set('--lk-surface',R.surface);set('--lk-muted',R.muted);set('--lk-line',R.line);
  el.querySelectorAll('.sf').forEach(x=>{x.dataset.lkAccent=x.style.getPropertyValue('--sf-accent')||'';x.style.setProperty('--sf-accent',R.accent)})}
 if(o.kind==='standard'){
  const h1=el.querySelector('h1');
  if(look.tagline&&h1){const p=document.createElement('p');p.className='lk-tag';p.textContent=String(look.tagline).slice(0,120);h1.after(p)}
  if(look.show_banner!==false&&URL_OK(look.banner_url)){const d=document.createElement('div');d.className='lk-banner';const i=document.createElement('img');i.alt='';i.loading='lazy';i.referrerPolicy='no-referrer';i.src=look.banner_url;i.onerror=()=>d.remove();d.appendChild(i);el.prepend(d)}}
}
// a template page's data with the storefront's own tagline, photos, banner switch and section order
function adjustInfo(info,look){if(!info||!look)return info;const s=Object.assign({},info.settings||{});
 if(look.tagline)s.tagline=look.tagline;if(URL_OK(look.banner_url))s.banner_url=look.banner_url;if(URL_OK(look.logo_url))s.logo_url=look.logo_url;
 if(look.show_banner===false)s.banner_url=null;
 const out=Object.assign({},info,{settings:s});
 const ord=Array.isArray(look.section_order)?look.section_order:[];
 if(ord.length&&Array.isArray(info.sections)){const idx=id=>{const i=ord.indexOf(id);return i<0?1000:i};
  out.sections=info.sections.slice().sort((a,b)=>(idx(a.id)-idx(b.id))||(a.position-b.position)).map((x,i)=>Object.assign({},x,{position:i}))}
 return out}
const photos=look=>!!look&&(look.layout==='grid'||look.layout==='feature');
// ---------- the editor in the Storefront tab ----------
const xcd=v=>'EC$'+Number(v||0).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
const imgOf=p=>URL_OK(p.imageUrl)?`<img src="${esc(p.imageUrl)}" alt="" loading="lazy" referrerpolicy="no-referrer">`:`<span class="lk-ph" aria-hidden="true">${esc((p.name||'?').charAt(0).toUpperCase())}</span>`;
function stdPreview(sf,vendor,ps){return `<span class="kicker">${sf.is_primary?'Vendor':'Storefront of '+esc(vendor.name)}</span><h1>${esc(sf.is_primary?vendor.name:sf.name)}</h1><p>${esc(vendor.about||'')}<br><span class="muted">${esc([sf.location_name,sf.address].filter(Boolean).join(', ')||vendor.location||'')}</span></p>
 <div class="grid">${ps.map(p=>`<div class="card"><div class="imgw">${imgOf(p)}</div><div class="body"><h3>${esc(p.name)}</h3><div class="muted">${esc(sf.is_primary?vendor.name:sf.name)}</div><div class="price">${esc(xcd(p.price))}</div><span class="btn sm">Add to cart</span></div></div>`).join('')}</div>`}
async function editor(el,o){
 const {sb,vendor,storefront:sf,canEdit}=o;const kind=sf.template_key?'template':'standard';
 const saved=sf.look||null;
 let L=Object.assign({theme:'classic',accent:'',background:'',heading_font:'site',body_font:'site',layout:'auto',show_banner:true,tagline:'',banner_url:'',logo_url:'',section_order:[]},saved||{});
 if(saved&&saved.theme!=='custom'){L.accent=saved.custom_accent||'';L.background=saved.custom_background||''}
 if(!HEX.test(L.accent||''))L.accent='';if(!HEX.test(L.background||''))L.background='';
 let info=null,msg=o.note||null;
 const ps=(o.products||[]).filter(p=>p.active!==false).slice(0,6).map(p=>({id:p.id,name:p.name,price:Number(p.price_xcd!=null?p.price_xcd:p.price||0),description:p.description||'',featured:!!p.featured,imageUrl:p.image_url||p.imageUrl||''}));
 if(!ps.length)ps.push({id:'a',name:'Sample item',price:25,description:'How your items will look.'},{id:'b',name:'Another item',price:12,description:''});
 if(kind==='template'){try{const r=await sb.rpc('shop_storefront',{p_vendor:vendor.id,p_preview:true});if(!r.error&&r.data)info=Object.assign({},r.data,{template:sf.template_key})}catch(e){}}
 const secs=()=>{const all=(info&&info.sections||[]).slice().sort((a,b)=>a.position-b.position),ord=L.section_order||[];const idx=x=>{const i=ord.indexOf(x.id);return i<0?1000+x.position:i};return all.sort((a,b)=>idx(a)-idx(b))};
 const sw=(name,list,cur)=>`<div class="lk-pal" role="group" aria-label="${name} palette">${list.map(h=>`<button type="button" class="lk-sw${cur===h?' on':''}" data-sw="${name}" data-hex="${h}" aria-label="${name} ${h}" title="${h}"></button>`).join('')}</div>`;
 const draw=()=>{
  const dis=canEdit?'':' disabled';
  el.innerHTML=`<form class="sfs-box lk-ed" id="lk-f" novalidate><h4>Look</h4>
  <p class="muted">Colours, fonts and layout for <b>${esc(sf.name)}</b> only. Each storefront has its own look. Classic keeps the page exactly as it looks today.${kind==='template'?' Your '+esc((C.storefront&&C.storefront.TEMPLATES[sf.template_key]||{}).label||'template')+' template keeps its menu, deals and ordering; the look changes its colours, fonts and item layout.':''}</p>
  ${canEdit?'':'<p class="notice">Only the shop owner can change the look.</p>'}
  ${msg?`<div class="notice ${msg.ok?'ok':'err'}" role="status">${esc(msg.t)}</div>`:''}
  <div class="lk-grid"><div class="lk-ctl">
  <fieldset class="lk-themes"${dis}><legend>Colour theme</legend>${Object.entries(THEMES).map(([k,t])=>`<label class="lk-th${L.theme===k?' on':''}"><input type="radio" name="lk-theme" value="${k}"${L.theme===k?' checked':''}><span class="lk-dot" data-th="${k}" aria-hidden="true"></span><span>${esc(t.label)}${t.note?' <small>'+esc(t.note)+'</small>':''}</span></label>`).join('')}</fieldset>
  <fieldset class="lk-custom"${L.theme==='custom'?'':' hidden'}${dis}><legend>Custom colours</legend>
   <label>Accent (buttons, headings, borders)<span class="lk-hexrow"><input type="color" id="lk-acc-c" value="${esc(L.accent||'#075985')}" aria-label="Accent colour picker"><input id="lk-acc" maxlength="7" placeholder="#075985" value="${esc(L.accent)}" autocapitalize="none" spellcheck="false" inputmode="text"></span></label>${sw('Accent',ACCENTS,L.accent)}
   <label>Background<span class="lk-hexrow"><input type="color" id="lk-bg-c" value="${esc(L.background||'#ffffff')}" aria-label="Background colour picker"><input id="lk-bg" maxlength="7" placeholder="#ffffff" value="${esc(L.background)}" autocapitalize="none" spellcheck="false"></span></label>${sw('Background',BACKS,L.background)}
  </fieldset>
  <div class="lk-contrast" id="lk-ct" role="status" aria-live="polite"></div>
  <fieldset${dis}><legend>Layout and fonts</legend>
   <label>Layout<select id="lk-layout">${Object.entries(LAYOUTS).map(([k,t])=>`<option value="${k}"${L.layout===k?' selected':''}>${esc(t)}</option>`).join('')}</select><small class="muted" id="lk-lnote">${esc(LAYOUT_NOTE[L.layout]||'')}</small></label>
   <label>Heading font<select id="lk-hf">${Object.entries(FONTS).map(([k,t])=>`<option value="${k}"${L.heading_font===k?' selected':''}>${esc(t)}</option>`).join('')}</select></label>
   <label>Text font<select id="lk-bf">${Object.entries(FONTS).map(([k,t])=>`<option value="${k}"${L.body_font===k?' selected':''}>${esc(t)}</option>`).join('')}</select></label>
  </fieldset>
  <fieldset${dis}><legend>Banner and words</legend>
   <label class="chk"><input type="checkbox" id="lk-banner"${L.show_banner!==false?' checked':''}> <span>Show the banner photo</span></label>
   <label>Tagline <small>(optional, this storefront only)</small><input id="lk-tag" maxlength="120" value="${esc(L.tagline||'')}" placeholder="${kind==='template'?'Uses your shop tagline':'e.g. Fresh from the harbour every morning'}"></label>
   <label>Banner photo link <small>(https://…)</small><input id="lk-bn" maxlength="500" value="${esc(L.banner_url||'')}" placeholder="${kind==='template'?'Uses your shop banner':'https://…'}" autocapitalize="none" spellcheck="false"></label>
   ${kind==='template'?`<label>Logo link <small>(https://…)</small><input id="lk-lg" maxlength="500" value="${esc(L.logo_url||'')}" placeholder="Uses your shop logo" autocapitalize="none" spellcheck="false"></label>`:''}
  </fieldset>
  ${kind==='template'&&secs().length>1?`<fieldset class="lk-secs"${dis}><legend>Section order</legend><ol>${secs().map((x,i,a)=>`<li data-sec="${esc(x.id)}"><span>${esc(x.name)}</span><button type="button" class="btn ghost sm" data-up="${i}"${i===0?' disabled':''} aria-label="Move ${esc(x.name)} up">↑</button><button type="button" class="btn ghost sm" data-dn="${i}"${i===a.length-1?' disabled':''} aria-label="Move ${esc(x.name)} down">↓</button></li>`).join('')}</ol></fieldset>`:''}
  ${canEdit?`<p class="lk-acts"><button class="btn" type="submit" id="lk-save">Save look</button> <button type="button" class="btn ghost" id="lk-reset"${saved?'':' disabled'}>Back to Classic</button></p>`:''}
  </div><div class="lk-prevwrap"><h5>Live preview <small class="muted">(not saved yet)</small></h5><div class="lk-prev" id="lk-prev" aria-label="Preview of ${esc(sf.name)}" inert></div></div></div></form>`;
  el.querySelectorAll('.lk-dot').forEach(d=>{const t=THEMES[d.dataset.th];if(t&&t.accent){d.style.setProperty('--a',t.accent);d.style.setProperty('--b',t.background)}});
  el.querySelectorAll('.lk-sw').forEach(b=>{if(HEX.test(b.dataset.hex))b.style.setProperty('--c',b.dataset.hex)});
  wire();preview()};
 const cur=()=>{const $=q=>el.querySelector(q),v=q=>($(q)||{value:''}).value.trim();
  return {theme:(el.querySelector('input[name=lk-theme]:checked')||{}).value||'classic',accent:v('#lk-acc').toLowerCase(),background:v('#lk-bg').toLowerCase(),layout:v('#lk-layout')||'auto',heading_font:v('#lk-hf')||'site',body_font:v('#lk-bf')||'site',
   show_banner:!!($('#lk-banner')||{}).checked,tagline:v('#lk-tag'),banner_url:v('#lk-bn'),logo_url:v('#lk-lg')||L.logo_url||'',section_order:L.section_order||[]}};
 const check=x=>{const pr=[];
  if(x.theme==='custom'){if(!HEX.test(x.accent)||!HEX.test(x.background))pr.push('Enter both colours as # and six of 0-9 or a-f, e.g. #1a7f8e.');else pr.push(...contrast(x.accent,x.background).problems)}
  if(/[<>]/.test(x.tagline))pr.push('The tagline cannot contain < or >.');
  if(x.banner_url&&!URL_OK(x.banner_url))pr.push('The banner photo must be an https:// link.');
  if(x.logo_url&&!URL_OK(x.logo_url))pr.push('The logo must be an https:// link.');
  return pr};
 const ctBox=x=>{const b=el.querySelector('#lk-ct');if(!b)return;const T=THEMES[x.theme];
  if(x.theme==='classic'){b.className='lk-contrast';b.innerHTML='<p class="muted">Classic uses the site colours (and your template accent), which are already checked for contrast.</p>';return}
  const a=x.theme==='custom'?x.accent:T.accent,g=x.theme==='custom'?x.background:T.background,ct=contrast(a,g);
  if(ct.bad){b.className='lk-contrast bad';b.innerHTML='<p><b>Check the colours.</b> '+esc(ct.problems[0])+'</p>';return}
  const row=(lab,v,need)=>`<li class="${v>=need?'pass':'fail'}"><span>${v>=need?'✓':'✗'}</span> ${lab}: <b>${v}:1</b> <small>(needs ${need}:1)</small></li>`;
  b.className='lk-contrast '+(ct.ok?'good':'bad');
  b.innerHTML=(ct.ok?'<p><b>Contrast check passed.</b> Text stays easy to read.</p>':'<p><b>Low contrast: this look cannot be saved.</b> '+esc(ct.problems.join(' '))+'</p>')
   +`<ul>${row('Text on background',ct.text,NEED.text)}${row('Button text on accent',ct.button,NEED.button)}${row('Accent on background',ct.accent,NEED.accent)}</ul>`};
 const preview=()=>{const box=el.querySelector('#lk-prev');if(!box)return;const x=cur(),pr=check(x);
  ctBox(x);const sv=el.querySelector('#lk-save');if(sv){sv.disabled=!!pr.length;sv.title=pr.join(' ')}
  const nb=el.querySelector('#lk-lnote');if(nb)nb.textContent=LAYOUT_NOTE[x.layout]||'';
  const show=Object.assign({},x,{tagline:/[<>]/.test(x.tagline)?'':x.tagline,banner_url:URL_OK(x.banner_url)?x.banner_url:'',logo_url:URL_OK(x.logo_url)?x.logo_url:''});
  if(x.theme==='custom'&&!contrast(x.accent,x.background).ok)show.theme='classic';
  clear(box);
  if(kind==='template'&&info&&C.storefront){const ctx={shop:{id:vendor.id,name:sf.is_primary?vendor.name:sf.name,location:[sf.location_name,sf.address].filter(Boolean).join(', ')||vendor.location||''},storefront:sf,products:ps,
    cart:{get:()=>({}),add:()=>{},count:()=>0},sb:null,helpers:{esc,xcd,productUrl:()=>'#',img:imgOf}};
   try{C.storefront.render(box,ctx,adjustInfo(info,show),{template:sf.template_key,previewNote:'Preview of your look',photos:photos(show)})}catch(e){box.innerHTML='<p class="muted">Preview not available.</p>'}
   apply(box,show,{kind:'template'})}
  else{box.innerHTML=stdPreview(sf,vendor,ps);apply(box,show,{kind:'standard'})}};
 const wire=()=>{const $=q=>el.querySelector(q);
  el.querySelectorAll('input[name=lk-theme]').forEach(r=>r.onchange=()=>{L=Object.assign(L,cur());el.querySelectorAll('.lk-th').forEach(x=>x.classList.toggle('on',x.contains(r)&&r.checked));$('.lk-custom').hidden=r.value!=='custom';
   if(r.value==='custom'&&!$('#lk-acc').value){$('#lk-acc').value='#075985';$('#lk-bg').value='#ffffff';$('#lk-acc-c').value='#075985';$('#lk-bg-c').value='#ffffff'}preview()});
  const pair=(t,c)=>{const ti=$(t),ci=$(c);if(!ti)return;ti.oninput=()=>{if(HEX.test(ti.value.trim()))ci.value=ti.value.trim().toLowerCase();preview()};ci.oninput=()=>{ti.value=ci.value.toLowerCase();preview()}};
  pair('#lk-acc','#lk-acc-c');pair('#lk-bg','#lk-bg-c');
  el.querySelectorAll('.lk-sw').forEach(b=>b.onclick=()=>{const t=b.dataset.sw==='Accent'?['#lk-acc','#lk-acc-c']:['#lk-bg','#lk-bg-c'];$(t[0]).value=b.dataset.hex;$(t[1]).value=b.dataset.hex;
   b.parentNode.querySelectorAll('.lk-sw').forEach(x=>x.classList.toggle('on',x===b));preview()});
  ['#lk-layout','#lk-hf','#lk-bf','#lk-banner'].forEach(q=>{if($(q))$(q).onchange=preview});['#lk-tag','#lk-bn','#lk-lg'].forEach(q=>{if($(q))$(q).oninput=preview});
  el.querySelectorAll('[data-up],[data-dn]').forEach(b=>b.onclick=()=>{L=Object.assign(L,cur());const ids=secs().map(s=>s.id),i=Number(b.dataset.up!=null?b.dataset.up:b.dataset.dn),j=b.dataset.up!=null?i-1:i+1;
   if(j<0||j>=ids.length)return;[ids[i],ids[j]]=[ids[j],ids[i]];L.section_order=ids;draw();const nb=el.querySelector('[data-sec="'+CSS.escape(ids[j])+'"] [data-'+(j<i?'up':'dn')+']');if(nb&&!nb.disabled)nb.focus()});
  const f=$('#lk-f');if(f)f.onsubmit=async e=>{e.preventDefault();if(!canEdit)return;const x=cur(),pr=check(x);if(pr.length){msg={t:pr.join(' '),ok:false};L=Object.assign(L,x);draw();return}
   const p=Object.assign({},x);if(p.theme!=='custom'){delete p.accent;delete p.background}if(kind!=='template'){delete p.logo_url;p.section_order=[]}
   const r=await sb.rpc('storefront_look_save',{p_storefront:sf.id,p});
   if(r.error){msg={t:String(r.error.message||'').replace(/^LOOK(_CONTRAST)?:\s*/,''),ok:false};L=Object.assign(L,x);draw();return}
   if(o.onSaved)o.onSaved(r.data,'Look saved. Shoppers see it on '+sf.name+' now.')};
  if($('#lk-reset'))$('#lk-reset').onclick=async()=>{if(!confirm('Put '+sf.name+' back to the Classic look?'))return;const r=await sb.rpc('storefront_look_reset',{p_storefront:sf.id});
   if(r.error){msg={t:String(r.error.message||'').replace(/^LOOK:\s*/,''),ok:false};draw();return}if(o.onSaved)o.onSaved(r.data,'Back to the Classic look.')};
 };
 draw();
}
C.look={THEMES,FONTS,LAYOUTS,ACCENTS,BACKS,NEED,contrast,ratio,resolve,apply,clear,adjustInfo,photos,editor,HEX};
})();

// v1.34 Customer languages. English (default and fallback), Español, Français, Português (Brasil), Deutsch, Italiano.
// v1.35 Vendor side in Spanish: vendor pages (see VEND) offer English and Español only. They use i18n/vendor_en.json and
// i18n/vendor_es.json on top of the customer dictionaries. A saved fr/pt/de/it choice (same cc_lang key) shows English on vendor
// pages and is kept for customer pages. Admin, receipts and PDFs stay English.
// Dictionaries: i18n/<lang>.json, one flat object of key -> text ({name} placeholders). en.json is the source of truth.
// CC_I18N.t(key, vars) returns the chosen language, then English, then the key itself.
// On customer pages only (see CUST), every English UI string from en.json that appears in the page (text, placeholder,
// aria-label, title, alt, button value, alert/confirm) is swapped for the chosen language, including text drawn later.
// Vendor-written text is never matched by the phrase list: elements with data-tr="kind:id:field" get their own
// translations from listing_translations_get (English when missing or stale). Elements inside [data-i18n-skip] or
// [translate=no] are left alone. Admin and every receipt/PDF stay English.
(function(){
'use strict';
const DICT_V='1.36.1';
const LANGS=[
 {c:'en',n:'English',loc:'en-GB',f:'gb'},{c:'es',n:'Español',loc:'es-ES',f:'es'},{c:'fr',n:'Français',loc:'fr-FR',f:'fr'},
 {c:'pt',n:'Português',loc:'pt-BR',f:'br'},{c:'de',n:'Deutsch',loc:'de-DE',f:'de'},{c:'it',n:'Italiano',loc:'it-IT',f:'it'}];
const CUST=['home','browse','vendor','product','cart','checkout','consumer','account','login','signup','offline','store','rewards'];
// Vendor pages: dashboard + Vendor Studio, Order Board (Tables/Tabs, Kitchen), POS, vendor application, plans, team invite. Spanish only.
const VEND=['vendordash','board','pos','apply','tiers','invite'];
const VLANGS=['en','es'];
const FLAGS={
 gb:'<svg viewBox="0 0 60 30" aria-hidden="true"><clipPath id="lpgb"><path d="M0 0v30h60V0z"/></clipPath><g clip-path="url(#lpgb)"><path d="M0 0v30h60V0z" fill="#012169"/><path d="M0 0l60 30m0-30L0 30" stroke="#fff" stroke-width="6"/><path d="M0 0l60 30m0-30L0 30" stroke="#C8102E" stroke-width="3"/><path d="M30 0v30M0 15h60" stroke="#fff" stroke-width="10"/><path d="M30 0v30M0 15h60" stroke="#C8102E" stroke-width="6"/></g></svg>',
 es:'<svg viewBox="0 0 3 2" aria-hidden="true"><path fill="#AA151B" d="M0 0h3v2H0z"/><path fill="#F1BF00" d="M0 .5h3v1H0z"/></svg>',
 fr:'<svg viewBox="0 0 3 2" aria-hidden="true"><path fill="#002395" d="M0 0h1v2H0z"/><path fill="#fff" d="M1 0h1v2H1z"/><path fill="#ED2939" d="M2 0h1v2H2z"/></svg>',
 br:'<svg viewBox="0 0 30 21" aria-hidden="true"><path fill="#009C3B" d="M0 0h30v21H0z"/><path fill="#FFDF00" d="M15 2.2 27.6 10.5 15 18.8 2.4 10.5z"/><circle cx="15" cy="10.5" r="5.2" fill="#002776"/><path d="M10.1 9.3c3.4-.5 6.9.2 9.8 2" stroke="#fff" stroke-width=".8" fill="none"/></svg>',
 de:'<svg viewBox="0 0 5 3" aria-hidden="true"><path d="M0 0h5v3H0z"/><path fill="#D00" d="M0 1h5v2H0z"/><path fill="#FFCE00" d="M0 2h5v1H0z"/></svg>',
 it:'<svg viewBox="0 0 3 2" aria-hidden="true"><path fill="#009246" d="M0 0h1v2H0z"/><path fill="#fff" d="M1 0h1v2H1z"/><path fill="#CE2B37" d="M2 0h1v2H2z"/></svg>'};
const LS={get(k){try{return localStorage.getItem(k)}catch(e){return null}},set(k,v){try{v==null?localStorage.removeItem(k):localStorage.setItem(k,v)}catch(e){}}};
const page=()=>(document.body&&document.body.dataset.page)||document.documentElement.dataset.page||'';
const isVend=()=>VEND.includes(page());
const known=c=>LANGS.some(l=>l.c===c);
const allowed=c=>known(c)&&(!isVend()||VLANGS.includes(c));
let saved=LS.get('cc_lang');if(!known(saved))saved=null;
const S={lang:'en',active:false,dict:{},en:{},ready:false,map:null,tpl:null,done:new WeakMap(),ours:new WeakMap(),waiters:[]};
const info=c=>LANGS.find(l=>l.c===c)||LANGS[0];

// ---------- dictionaries (fetched once, then kept in localStorage for an instant, offline start) ----------
function cached(l){try{const j=JSON.parse(LS.get('cc_i18n_'+l)||'null');return j&&j._v===DICT_V?j:null}catch(e){return null}}
async function fetchDict(l){const c=cached(l);if(c)return c;try{const r=await fetch('i18n/'+l+'.json',{cache:'no-cache'});if(!r.ok)throw 0;const j=await r.json();if(j._v===DICT_V)LS.set('cc_i18n_'+l,JSON.stringify(j));return j}catch(e){return null}}
const norm=s=>String(s).replace(/\s+/g,' ').trim();
function fill(str,vars){return String(str).replace(/\{(\w+)\}/g,(m,k)=>vars&&vars[k]!=null?vars[k]:m)}
function t(key,vars){const v=(S.dict&&S.dict[key])??(S.en&&S.en[key]);return fill(v==null?key:v,vars)}
// Typed placeholders: {n} must be a number, {amount} money, {when}/{time}/{date} must hold a digit; others match any text.
const NUM='([\\d][\\d.,]*)',MONEY='((?:[-+−]\\s?)?(?:EC\\$\\s?)?\\d[\\d.,]*(?:\\s?XCD)?)',DT='([^]*?\\d[^]*?)';
const PH={n:NUM,m:NUM,total:NUM,w:NUM,h:NUM,x:NUM,amount:MONEY,was:MONEY,when:DT,time:DT,date:DT};
function build(){S.map=new Map();S.tpl=[];
 for(const [k,v] of Object.entries(S.en)){if(k[0]==='_'||typeof v!=='string')continue;const e=norm(v);if(!e)continue;
  if(/\{\w+\}/.test(e)){const names=[];const lit=e.replace(/\{\w+\}/g,'').trim();if(!/[A-Za-z]{2}/.test(lit))continue;
   const re=new RegExp('^'+e.split(/(\{\w+\})/).map(p=>{const m=p.match(/^\{(\w+)\}$/);if(m){names.push(m[1]);return PH[m[1]]||'(.*?)'}return p.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')}).join('')+'$');
   S.tpl.push({k,re,names,len:lit.length})}
  else if(!S.map.has(e))S.map.set(e,k)}
 S.tpl.sort((a,b)=>b.len-a.len)}
function trCore(s){const k=S.map.get(s);if(k!==undefined){const v=S.dict[k];return v==null?null:v}
 // 'A · B' where every part has its own entry: use those (beats a loose template such as '{a} order{b} · {c}')
 if(s.includes(' · ')){const ps=s.split(' · ');if(ps.length>1){const o=[];for(const x of ps){const y=x.trim()?trCore(x.trim()):null;if(y==null)break;o.push(y)}if(o.length===ps.length)return o.join(' · ')}}
 for(const p of S.tpl){const m=s.match(p.re);if(m){const v=S.dict[p.k];if(v==null)return null;const vars={};p.names.forEach((n,i)=>{const x=m[i+1],nx=norm(x),y=nx&&/[A-Za-z]/.test(nx)?trCore(nx):null;vars[n]=y!=null?x.match(/^\s*/)[0]+y+x.match(/\s*$/)[0]:x});return fill(v,vars)}}
 // 'A · B · C': translate each part on its own (e.g. 'Size: Large · Toppings: Ham')
 if(s.includes(' · ')){const parts=s.split(' · ');if(parts.length>1){let hit=false;const o=parts.map(x=>{const y=x.trim()?trCore(x.trim()):null;if(y!=null){hit=true;return y}return x});if(hit)return o.join(' · ')}}
 return null}
function tr(s){if(s==null)return null;const str=String(s);const core=norm(str);if(!core||!/[A-Za-z]/.test(core))return null;
 const out=trCore(core);if(out==null||out===core)return null;const lead=str.match(/^\s*/)[0],trail=str.match(/\s*$/)[0];return lead+out+trail}

// ---------- page translation ----------
const SKIPTAG={SCRIPT:1,STYLE:1,NOSCRIPT:1,TEXTAREA:1,CODE:1,PRE:1,svg:1,SVG:1};
const ATTRS=['placeholder','aria-label','title','alt'];
function skipped(el){for(let e=el;e&&e.nodeType===1;e=e.parentElement){if(SKIPTAG[e.tagName])return true;if(e.hasAttribute('data-i18n-skip')||e.getAttribute('translate')==='no'||e.hasAttribute('data-tr')||e.isContentEditable)return true}return false}
// words whose Spanish depends on where they sit (an element with data-i18n-ctx): a table that is Free is 'Libre', a price is 'Gratis'
const CTX={tbl:{es:{'Free':'Libre','Closed':'Cerrada'}}};
function ctxTr(p,s){const c=p.closest&&p.closest('[data-i18n-ctx]');if(!c)return null;const m=CTX[c.getAttribute('data-i18n-ctx')];const x=m&&m[S.lang];const k=norm(s);return x&&Object.prototype.hasOwnProperty.call(x,k)?s.match(/^\s*/)[0]+x[k]+s.match(/\s*$/)[0]:null}
function doText(n){if(S.ours.get(n)===n.nodeValue)return;const p=n.parentElement;if(!p||skipped(p))return;const v=ctxTr(p,n.nodeValue)??tr(n.nodeValue);if(v!=null){n.nodeValue=v;S.ours.set(n,v)}}
function doAttrs(el){if(skipped(el))return;let m=S.done.get(el);if(!m){m={};S.done.set(el,m)}
 for(const a of ATTRS){const v=el.getAttribute(a);if(v&&m[a]!==v){const x=tr(v);if(x!=null){el.setAttribute(a,x);m[a]=x}else m[a]=v}}
 if(el.tagName==='INPUT'&&/^(button|submit|reset)$/i.test(el.type)&&el.value&&m.value!==el.value){const x=tr(el.value);if(x!=null){el.value=x;m.value=x}else m.value=el.value}}
function walk(root){if(!root)return;if(root.nodeType===3){doText(root);return}if(root.nodeType!==1&&root.nodeType!==9&&root.nodeType!==11)return;
 if(root.nodeType===1){if(SKIPTAG[root.tagName])return;doAttrs(root)}
 const w=document.createTreeWalker(root,NodeFilter.SHOW_TEXT|NodeFilter.SHOW_ELEMENT,{acceptNode:n=>n.nodeType===1&&(SKIPTAG[n.tagName]||n.hasAttribute('data-i18n-skip')||n.getAttribute('translate')==='no'||n.hasAttribute('data-tr'))?NodeFilter.FILTER_REJECT:NodeFilter.FILTER_ACCEPT});
 let n;while((n=w.nextNode())){if(n.nodeType===3)doText(n);else doAttrs(n)}}
let pend=new Set(),raf=0;
function queue(n){pend.add(n);if(!raf)raf=requestAnimationFrame(flush)}
function flush(){raf=0;const list=[...pend];pend.clear();list.forEach(n=>{if(n.isConnected!==false)walk(n)});listings();if(document.title){const x=tr(document.title);if(x)document.title=x}}
function observe(){new MutationObserver(ms=>{for(const m of ms){if(m.type==='childList')m.addedNodes.forEach(queue);else queue(m.target)}}).observe(document.documentElement,{subtree:true,childList:true,characterData:true,attributes:true,attributeFilter:ATTRS.concat(['value'])})}
function wrapDialogs(){const w=f=>function(m){return f.call(window,m==null?m:(tr(String(m))??m),...[].slice.call(arguments,1))};
 window.alert=w(window.alert);window.confirm=w(window.confirm);window.prompt=w(window.prompt)}
// Dates and month names follow the language (EC$ amounts and the AST label are left as they are).
function patchDates(loc){const P=Date.prototype;const sw=a=>a===undefined||a===null||(Array.isArray(a)&&!a.length)||a==='en-US'||a==='en-GB'||a==='en'||(Array.isArray(a)&&/^en-(US|GB)$|^en$/.test(a[0]));
 ['toLocaleString','toLocaleDateString','toLocaleTimeString'].forEach(f=>{const o=P[f];P[f]=function(l,opt){return o.call(this,sw(l)?loc:l,opt)}})}

// ---------- vendor-written text (listing_translations) ----------
const LT={got:new Map(),asked:new Set(),busy:false};
function listings(){if(S.lang==='en'||!S.active)return;const els=document.querySelectorAll('[data-tr]');if(!els.length)return;const need=[];
 els.forEach(el=>{const [kind,id,field]=(el.dataset.tr||'').split(':');if(!kind||!id)return;const k=kind+':'+id;
  if(!el.hasAttribute('data-tr-en'))el.setAttribute('data-tr-en',el.textContent);
  const v=LT.got.get(k+':'+(field||'name'));
  if(v!==undefined){const want=v==null?el.getAttribute('data-tr-en'):v;if(el.textContent!==want){el.textContent=want;if(v!=null){el.setAttribute('lang',S.lang)}else el.removeAttribute('lang')}}
  else if(!LT.asked.has(k)){LT.asked.add(k);need.push({kind,id})}});
 if(need.length)fetchListings(need)}
async function fetchListings(items){try{if(!window.CC||!window.CC.configured||!window.CC.client)return;const sb=await window.CC.client();
  for(let i=0;i<items.length;i+=300){const part=items.slice(i,i+300);const r=await sb.rpc('listing_translations_get',{p_lang:S.lang,p_items:part});
   const rows=(!r.error&&Array.isArray(r.data))?r.data:[];
   part.forEach(x=>['name','description','pickup_note'].forEach(f=>{if(!LT.got.has(x.kind+':'+x.id+':'+f))LT.got.set(x.kind+':'+x.id+':'+f,null)}));
   rows.forEach(x=>LT.got.set(x.kind+':'+x.id+':'+x.field,x.text))}
 }catch(e){}finally{listings()}}

// ---------- picker (top-right of the header) ----------
function pickerHtml(){const cur=info(S.lang);
 return `<div class="lp" id="langPick" data-i18n-skip><button type="button" class="lp-btn" id="lpBtn" aria-haspopup="true" aria-expanded="false" aria-controls="lpMenu" aria-label="${cur.n} – ${t('lang.choose')}"><span class="lp-flag">${FLAGS[cur.f]}</span><span class="lp-name" lang="${cur.c}">${cur.n}</span><svg class="lp-caret" viewBox="0 0 10 6" aria-hidden="true"><path d="M1 1l4 4 4-4"/></svg></button>
 <ul class="lp-menu" id="lpMenu" role="menu" aria-label="${t('lang.choose')}" hidden>${LANGS.filter(l=>allowed(l.c)).map(l=>`<li role="none"><button type="button" role="menuitemradio" aria-checked="${l.c===S.lang}" data-lang="${l.c}" lang="${l.c}" tabindex="-1"><span class="lp-flag">${FLAGS[l.f]}</span><span>${l.n}</span>${l.c===S.lang?'<span class="lp-tick" aria-hidden="true">✓</span>':''}</button></li>`).join('')}</ul></div>`}
function choose(c){if(!allowed(c))return;LS.set('cc_lang_sugg','done');
 // on a vendor page showing English only because fr/pt/de/it is saved, picking English keeps that customer choice
 if(c===S.lang&&isVend()&&saved&&!VLANGS.includes(saved)){closeMenu();return}
 LS.set('cc_lang',c);if(c===S.lang){closeMenu();return}location.reload()}
function openMenu(focusIdx){const b=document.getElementById('lpBtn'),m=document.getElementById('lpMenu');if(!b||!m)return;m.hidden=false;b.setAttribute('aria-expanded','true');
 const items=[...m.querySelectorAll('[data-lang]')];const i=focusIdx!=null?focusIdx:Math.max(0,items.findIndex(x=>x.dataset.lang===S.lang));(items[(i+items.length)%items.length]||items[0]).focus()}
function closeMenu(refocus){const b=document.getElementById('lpBtn'),m=document.getElementById('lpMenu');if(!b||!m||m.hidden)return;m.hidden=true;b.setAttribute('aria-expanded','false');if(refocus)b.focus()}
function wirePicker(el){const b=el.querySelector('#lpBtn'),m=el.querySelector('#lpMenu');
 b.addEventListener('click',()=>m.hidden?openMenu():closeMenu());
 b.addEventListener('keydown',e=>{if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();openMenu(e.key==='ArrowUp'?-1:null)}});
 m.addEventListener('click',e=>{const x=e.target.closest('[data-lang]');if(x)choose(x.dataset.lang)});
 m.addEventListener('keydown',e=>{const items=[...m.querySelectorAll('[data-lang]')];const i=items.indexOf(document.activeElement);
  if(e.key==='ArrowDown'){e.preventDefault();items[(i+1)%items.length].focus()}else if(e.key==='ArrowUp'){e.preventDefault();items[(i-1+items.length)%items.length].focus()}
  else if(e.key==='Home'){e.preventDefault();items[0].focus()}else if(e.key==='End'){e.preventDefault();items[items.length-1].focus()}
  else if(e.key==='Escape'){e.preventDefault();closeMenu(true)}else if(e.key==='Tab'){closeMenu()}});
 document.addEventListener('click',e=>{if(!el.contains(e.target))closeMenu()})}
function mountPicker(){if(document.getElementById('langPick'))return true;const row=document.querySelector('header .row');if(!row)return false;
 const chip=row.querySelector('#roleChip');if(chip)chip.insertAdjacentHTML('afterend',pickerHtml());else row.insertAdjacentHTML('beforeend',pickerHtml());const el=document.getElementById('langPick');wirePicker(el);document.body.classList.add('has-lp');placePicker();
 if(!placePicker.wired){placePicker.wired=true;window.addEventListener('resize',placePicker)}return true}
// Desktop (>=761px): the header row is one line (logo, role chip, nav) with no room at its right end, so the picker goes to the
// right end of the preview banner above it (still the top-right corner). Phone: the picker stays in the header row.
function placePicker(){const el=document.getElementById('langPick');if(!el)return;const desk=window.matchMedia('(min-width:761px)').matches;
 const banner=document.querySelector('.banner'),row=document.querySelector('header .row');
 if(desk&&banner){if(el.parentNode!==banner)banner.appendChild(el);document.body.classList.add('lp-banner')}
 else if(row&&el.parentNode!==row){const chip=row.querySelector('#roleChip');if(chip)chip.insertAdjacentElement('afterend',el);else row.appendChild(el);document.body.classList.remove('lp-banner')}
 else if(!desk)document.body.classList.remove('lp-banner')}

// ---------- one-time suggestion ----------
function suggest(){if(saved||LS.get('cc_lang_sugg')||page()==='offline')return;const prefs=(navigator.languages&&navigator.languages.length?navigator.languages:[navigator.language||'']).map(x=>String(x).toLowerCase().slice(0,2));
 const c=prefs.find(x=>allowed(x));if(!c||c==='en')return;const l=info(c);
 fetchDict(c).then(d=>{const q=(d&&d['lang.suggest'])||'View this site in {lang}?';const yes=(d&&d['lang.suggest_yes'])||'Yes';
  const bar=document.createElement('div');bar.className='lp-sugg';bar.id='lpSugg';bar.setAttribute('role','region');bar.setAttribute('aria-label','Language');bar.setAttribute('data-i18n-skip','');
  bar.innerHTML=`<span class="lp-flag">${FLAGS[l.f]}</span><p><span lang="${c}">${fill(q,{lang:l.n})}</span> <small>View this site in ${l.n}?</small></p><button type="button" class="btn lp-yes" lang="${c}">${yes} · ${l.n}</button><button type="button" class="btn ghost lp-no">No, thanks</button>`;
  const hdr=document.querySelector('header');(hdr?hdr.parentNode:document.body).insertBefore(bar,hdr?hdr.nextSibling:document.body.firstChild);
  bar.querySelector('.lp-yes').onclick=()=>choose(c);bar.querySelector('.lp-no').onclick=()=>{LS.set('cc_lang_sugg','done');bar.remove()}})}

// ---------- start ----------
function onBody(f){if(document.body)f();else document.addEventListener('DOMContentLoaded',f)}
const pReady=new Promise(res=>S.waiters.push(res));
function start(){S.active=CUST.includes(page())||isVend();
 const want=S.active?(isVend()&&!VLANGS.includes(saved)?'en':(saved||'en')):'en';S.lang=want;document.documentElement.lang=want==='pt'?'pt-BR':want;
 window.CC_I18N.lang=want;
 if(!S.active){S.ready=true;S.waiters.forEach(f=>f());return}
 const go=()=>{build();S.ready=true;if(want!=='en'){patchDates(info(want).loc);wrapDialogs();walk(document.body);listings();if(document.title){const x=tr(document.title);if(x)document.title=x}observe()}
  document.documentElement.classList.remove('i18n-wait');S.waiters.forEach(f=>f());
  let tries=0;const mp=()=>{if(!mountPicker()&&++tries<120)setTimeout(mp,60)};if(page()!=='offline')mp();suggest()};
 const V=isVend(),ve=V?cached('vendor_en'):null,vd=V&&want!=='en'?cached('vendor_'+want):null;
 const ce=cached('en'),cd=want==='en'?ce:cached(want);
 if(ce&&cd&&(!V||(ve&&(want==='en'||vd)))){S.en=V?Object.assign({},ce,ve):ce;S.dict=want==='en'?S.en:(V?Object.assign({},cd,vd):cd);go();return}
 if(want!=='en'){document.documentElement.classList.add('i18n-wait');setTimeout(()=>document.documentElement.classList.remove('i18n-wait'),1500)}
 Promise.all([fetchDict('en'),want==='en'?null:fetchDict(want),V?fetchDict('vendor_en'):null,V&&want!=='en'?fetchDict('vendor_'+want):null]).then(([e,d,ve2,vd2])=>{S.en=Object.assign({},e||{},ve2||{});S.dict=want==='en'?S.en:Object.assign({},d||{},vd2||{});go()})}
window.CC_I18N={t,tr:s=>tr(s)??s,lang:'en',langs:LANGS.map(l=>({code:l.c,name:l.n,locale:l.loc})),flags:FLAGS,set:choose,ready:()=>pReady,
 locale:()=>info(S.lang).loc,active:()=>S.active,_s:S,refreshListings:()=>{LT.asked.clear();listings()}};
onBody(start);
})();

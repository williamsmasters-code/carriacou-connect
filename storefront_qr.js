// v1.37 Storefront QR code (pt199u: "For storefronts, lets have a QR code that can direct people directly to their storefront page.").
// A "Storefront QR code" card on the vendor dashboard and in the Storefront tab (Studio): QR preview, the link with Copy link,
// Download PNG (about 1024 px or more), Print sign (A5/A4) and Share on phones that support the Web Share API.
// Links (the ones the site already uses): main storefront vendor.html?id=<shop id> (the shop id never changes, also not on a rename);
// an extra storefront vendor.html?s=<web address> (an old web address keeps working through the storefront slug aliases).
// QR codes are drawn in the browser with qrcode-generator 2.0.4 (MIT), vendored as vendor/qrcode-generator-2.0.4.js. No CDN.
// All tiers. No database change.
(function(){
const C=window.CC||(window.CC={});
const esc=C.esc||(s=>String(s==null?'':s).replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';'));
const EC='Q',QUIET=4;          // error correction Q, quiet zone of 4 modules on every side
const base=()=>new URL('.',location.href).href;
const mainUrl=vendorId=>base()+'vendor.html?id='+encodeURIComponent(vendorId);
const extraUrl=slug=>base()+'vendor.html?s='+encodeURIComponent(slug);
const fileName=(shop,extra)=>String(shop||'storefront').normalize('NFKD').replace(/[\u0300-\u036f]/g,'').replace(/[^A-Za-z0-9]+/g,'-').replace(/^-+|-+$/g,'').slice(0,60)+(extra?'-'+String(extra).normalize('NFKD').replace(/[^A-Za-z0-9]+/g,'-').replace(/^-+|-+$/g,'').slice(0,40):'')+'-storefront-qr.png';

let libP=null;
function loadLib(){if(window.qrcode)return Promise.resolve(window.qrcode);if(libP)return libP;
 libP=new Promise((res,rej)=>{const s=document.createElement('script');s.src='vendor/qrcode-generator-2.0.4.js';s.onload=()=>window.qrcode?res(window.qrcode):rej(new Error('QR library did not load'));s.onerror=()=>{libP=null;rej(new Error('QR library did not load'))};document.head.appendChild(s)});
 return libP}

function make(text){const q=window.qrcode(0,EC);q.addData(text);q.make();return q}
// draw on a canvas of at least minPx pixels, whole pixels per module, white background
function canvasFor(text,minPx){const q=make(text),n=q.getModuleCount(),cells=n+QUIET*2,scale=Math.max(1,Math.ceil(minPx/cells));
 const cv=document.createElement('canvas');cv.width=cv.height=cells*scale;const g=cv.getContext('2d');
 g.fillStyle='#fff';g.fillRect(0,0,cv.width,cv.height);g.fillStyle='#000';
 for(let r=0;r<n;r++)for(let c=0;c<n;c++)if(q.isDark(r,c))g.fillRect((c+QUIET)*scale,(r+QUIET)*scale,scale,scale);
 cv.dataset.modules=n;return cv}
const pngBlob=cv=>new Promise(res=>cv.toBlob(res,'image/png'));

function download(blob,name){const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=name;document.body.appendChild(a);a.click();setTimeout(()=>{URL.revokeObjectURL(a.href);a.remove()},4000)}

async function copy(text){try{await navigator.clipboard.writeText(text);return true}catch(e){
 try{const t=document.createElement('textarea');t.value=text;t.setAttribute('readonly','');t.style.position='fixed';t.style.opacity='0';document.body.appendChild(t);t.select();const ok=document.execCommand('copy');t.remove();return ok}catch(e2){return false}}}

// Printable sign: shop name, QR, "Scan to shop / order online" with a small Spanish line, Carriacou Connect.
function signHtml(name,dataUrl,url){
 return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(name)} – Storefront QR code</title>
<style>
 @page{size:A5 portrait;margin:10mm}
 html,body{margin:0;padding:0;background:#fff;color:#04202c;font-family:system-ui,-apple-system,"Segoe UI",Roboto,Arial,sans-serif}
 .sign{box-sizing:border-box;max-width:128mm;margin:0 auto;padding:8mm 6mm;text-align:center;border:1.2mm solid #04202c;border-radius:4mm}
 .brand{font-size:12pt;letter-spacing:.04em;text-transform:uppercase;color:#0f6b6b;font-weight:700;margin:0 0 3mm}
 h1{font-size:26pt;line-height:1.15;margin:0 0 5mm;overflow-wrap:anywhere}
 img.qr{width:86mm;height:86mm;image-rendering:pixelated;display:block;margin:0 auto 4mm}
 .scan{font-size:20pt;font-weight:800;margin:2mm 0 1mm}
 .scan-es{font-size:13pt;color:#33505a;margin:0 0 4mm}
 .url{font-size:8.5pt;color:#33505a;overflow-wrap:anywhere;margin:0}
 .foot{font-size:12pt;font-weight:700;margin:4mm 0 0}
 .tools{text-align:center;margin:6mm auto}
 .tools button{font-size:12pt;padding:.5em 1.2em}
 @media print{.tools{display:none}.sign{border-width:1mm}}
 @media (min-width:900px){@page{size:A4 portrait;margin:14mm} .sign{max-width:170mm;padding:12mm 8mm} h1{font-size:34pt} img.qr{width:115mm;height:115mm} .scan{font-size:26pt} .scan-es{font-size:16pt}}
</style></head><body>
<div class="tools"><button type="button" onclick="window.print()">Print</button></div>
<div class="sign" id="qr-sign">
 <p class="brand">Carriacou Connect</p>
 <h1>${esc(name)}</h1>
 <img class="qr" src="${dataUrl}" alt="QR code for ${esc(name)}">
 <p class="scan">Scan to shop / order online</p>
 <p class="scan-es" lang="es">Escanea para comprar / pedir en línea</p>
 <p class="url">${esc(url)}</p>
 <p class="foot">Carriacou Connect · Shop the island, Online</p>
</div>
<script>window.addEventListener('load',function(){setTimeout(function(){try{window.print()}catch(e){}},300)});<\/script>
</body></html>`}

function printSign(name,url){const w=window.open('','_blank');if(!w)return false;
 const cv=canvasFor(url,1024);w.document.open();w.document.write(signHtml(name,cv.toDataURL('image/png'),url));w.document.close();return true}

const canShare=()=>{try{return typeof navigator.share==='function'}catch(e){return false}};

// items: [{name, url, file, note}]
function cardHtml(items,where){
 const many=items.length>1;
 return `<section class="sfqr" id="sfqr-${where}" aria-labelledby="sfqr-h-${where}">
  <h3 id="sfqr-h-${where}">Storefront QR code</h3>
  <p class="muted">Customers scan this code with their phone camera to open your storefront and order online. Print the sign for your counter, door or flyers.</p>
  ${many?`<p class="sfqr-pick"><label>Storefront <select class="sfqr-sel">${items.map((x,i)=>`<option value="${i}">${esc(x.name)}</option>`).join('')}</select></label></p>`:''}
  <div class="sfqr-body">
   <div class="sfqr-prev"><canvas class="sfqr-cv" role="img" aria-label="QR code"></canvas></div>
   <div class="sfqr-info">
    <p class="sfqr-name"></p>
    <label class="sfqr-urll">Storefront link<input class="sfqr-url" type="text" readonly translate="no" data-i18n-skip></label>
    <p class="sfqr-note muted" hidden></p>
    <div class="sfqr-acts">
     <button type="button" class="btn ghost sm sfqr-copy">Copy link</button>
     <button type="button" class="btn sm sfqr-png">Download PNG</button>
     <button type="button" class="btn ghost sm sfqr-print">Print sign</button>
     ${canShare()?'<button type="button" class="btn ghost sm sfqr-share">Share</button>':''}
    </div>
    <p class="sfqr-msg" role="status" aria-live="polite"></p>
   </div>
  </div>
 </section>`}

async function render(el,items,where){
 if(!el)return;
 items=(items||[]).filter(x=>x&&x.url);
 if(!items.length){el.innerHTML='';return}
 el.innerHTML=cardHtml(items,where);
 const root=el.querySelector('.sfqr');let cur=0;
 const msg=t=>{root.querySelector('.sfqr-msg').textContent=t};
 try{await loadLib()}catch(e){root.querySelector('.sfqr-prev').innerHTML='<p class="notice err">The QR code could not be drawn. Refresh the page.</p>';return}
 const show=()=>{const it=items[cur];
  const cv=canvasFor(it.url,240),prev=root.querySelector('.sfqr-prev');prev.innerHTML='';cv.className='sfqr-cv';cv.setAttribute('role','img');cv.setAttribute('aria-label','QR code');prev.appendChild(cv);
  root.querySelector('.sfqr-name').textContent=it.name;
  root.querySelector('.sfqr-url').value=it.url;
  const n=root.querySelector('.sfqr-note');n.hidden=!it.note;n.textContent=it.note||'';
  msg('')};
 const sel=root.querySelector('.sfqr-sel');if(sel)sel.onchange=()=>{cur=+sel.value||0;show()};
 root.querySelector('.sfqr-copy').onclick=async()=>{msg(await copy(items[cur].url)?'Link copied.':'Could not copy. Select the link and copy it.')};
 root.querySelector('.sfqr-png').onclick=async()=>{const it=items[cur];const b=await pngBlob(canvasFor(it.url,1024));if(!b){msg('The PNG could not be made.');return}download(b,it.file);msg('PNG downloaded.')};
 root.querySelector('.sfqr-print').onclick=()=>{const it=items[cur];if(!printSign(it.name,it.url))msg('Allow pop-ups for this site to open the print sign.')};
 const sh=root.querySelector('.sfqr-share');if(sh)sh.onclick=async()=>{const it=items[cur];
  try{const b=await pngBlob(canvasFor(it.url,1024));const f=b&&window.File?new File([b],it.file,{type:'image/png'}):null;
   if(f&&navigator.canShare&&navigator.canShare({files:[f]})){await navigator.share({title:it.name,text:it.name,url:it.url,files:[f]});return}
   await navigator.share({title:it.name,text:it.name,url:it.url})}catch(e){if(!e||e.name!=='AbortError')msg('Could not share. Use Copy link instead.')}};
 show()}

// Dashboard: the main storefront. Extra open storefronts are listed when the Storefront tab data is already loaded (no extra request here).
function dashItems(vendor,list){
 const items=[{name:vendor.name,url:mainUrl(vendor.id),file:fileName(vendor.name)}];
 (list||[]).filter(s=>!s.is_primary&&s.status==='live'&&(!s.grace_until||new Date(s.grace_until)>new Date())).forEach(s=>items.push({name:s.name,url:extraUrl(s.slug),file:fileName(vendor.name,s.name),note:'This extra storefront link uses its web address. If you change the web address later, codes printed with the old address still open it.'}));
 return items}
async function dashboard(el,o){const vendor=o.vendor;if(!vendor||!vendor.id)return;
 if(vendor.status&&vendor.status!=='approved'){el.innerHTML='';return}
 await render(el,dashItems(vendor,null),'dash');
 // extra storefronts: read-only list (shop_storefronts), only when the shop may have more than one
 try{if(o.sb){const r=await o.sb.rpc('shop_storefronts',{p_vendor_ids:[vendor.id]});
  const all=r&&!r.error&&Array.isArray(r.data)&&r.data[0]?(r.data[0].storefronts||[]):[];
  if(all.some(x=>!x.is_primary))await render(el,dashItems(vendor,all),'dash')}}catch(e){}}
  const all=r&&!r.error&&Array.isArray(r.data)&&r.data[0]?(r.data[0].storefronts||[]):[];
  if(all.filter(s=>!s.is_primary).length)await render(el,dashItems(vendor,all.map(s=>Object.assign({status:'live'},s))),'dash')}}catch(e){}}

// Storefront tab: the selected storefront
function studio(el,vendor,s){if(!el)return;
 if(!s||!(s.is_primary||s.status==='live')){el.innerHTML=s&&!s.is_primary?`<section class="sfqr sfqr-off"><h3>Storefront QR code</h3><p class="muted">The QR code is shown once this storefront is open.</p></section>`:'';return}
 const it=s.is_primary?{name:vendor.name,url:mainUrl(vendor.id),file:fileName(vendor.name)}
  :{name:s.name,url:extraUrl(s.slug),file:fileName(vendor.name,s.name),note:'This extra storefront link uses its web address. If you change the web address later, codes printed with the old address still open it.'};
 render(el,[it],'studio')}

C.storefrontQR={mainUrl,extraUrl,fileName,canvasFor,dashboard,studio,render,EC};
})();

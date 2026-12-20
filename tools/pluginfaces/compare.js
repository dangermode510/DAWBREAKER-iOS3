// Side-by-side check: each approved face drawn as the approved page draws it, and by the app's host
// (Resources/PluginFaces/dbface_host.js) from the same sound, written out as image pairs (diff.py compares).
// Usage: node compare.js <approved dir: the dbface_*.js set> <app dir> <out dir> [face names...]
const {chromium}=require('playwright');const fs=require('fs'),path=require('path');
const [,,AP,APP,OUT,...only]=process.argv;fs.mkdirSync(OUT,{recursive:true});
const order=['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8'];
const T=7.3; // seconds into the loop
(async()=>{const b=await chromium.launch();
 const A=order.map(f=>fs.readFileSync(path.join(AP,'dbface_'+f+'.js'),'utf8'));
 const B=order.map(f=>fs.readFileSync(path.join(APP,'dbface_'+f+'.js'),'utf8'));
 const host=fs.readFileSync(path.join(APP,'dbface_host.js'),'utf8'),rebuilt=fs.readFileSync(path.join(APP,'dbface_rebuilt.js'),'utf8'),hud=fs.readFileSync(path.join(APP,'dbface_hud.js'),'utf8');
 // Faces rebuilt after approval (dbface_rebuilt.js REBUILT) are new designs: drawn by the app page, not compared.
 const REB=(rebuilt.match(/const REBUILT=\[([^\]]*)\]/)||[,''])[1].split(',').map(t=>t.trim().replace(/'/g,'')).filter(Boolean);
 // Faces drawn as HUD faces (dbface_hud.js: all but HUD_SKIP) are new designs too.
 const SKIP=(hud.match(/const HUD_SKIP=new Set\(\[([^\]]*)\]/)||[,''])[1].split(',').map(t=>t.trim().replace(/'/g,'')).filter(Boolean);
 const css='<style>html,body{margin:0;background:#000}canvas{position:absolute}</style>';
 const pageA=`<!DOCTYPE html><html><head>${css}</head><body><canvas id="fc"></canvas>${A.map(s=>'<script>'+s+'<\/script>').join('')}</body></html>`;
 const pageB=`<!DOCTYPE html><html><head>${css}</head><body><canvas id="fc"></canvas>${B.map(s=>'<script>'+s+'<\/script>').join('')}<script>${rebuilt}<\/script><script>${hud}<\/script><script>window.__dl=BL.slice();window.__dr=BR.slice();<\/script><script>${host}<\/script></body></html>`;
 const names=await (async()=>{const p=await b.newPage();await p.setContent(pageA);const n=await p.evaluate(()=>FACES.map(f=>f.name));await p.close();return n})();
 const res=[];
 for(const name of names){if(only.length&&!only.includes(name))continue;if(REB.includes(name)||!SKIP.includes(name)){console.log('rebuilt since approval, not compared: '+name);continue}
  const shot=async(html,setup)=>{const p=await b.newPage({viewport:{width:1000,height:600},deviceScaleFactor:2});const errs=[];p.on('pageerror',e=>errs.push(e.message));p.on('console',m=>{if(m.type()==='error')errs.push(m.text())});
      await p.setContent(html);await p.evaluate(setup,{name,T});const png=await p.evaluate(()=>document.getElementById('fc').toDataURL('image/png'));await p.close();return{png,errs}};
  const a=await shot(pageA,({name,T})=>{const F=FACES.find(f=>f.name===name),c=document.getElementById('fc');c.width=2000;c.height=1200;S.upd(T+LEN/SR);const ch=document.createElement('canvas');paint(F,c,ch,2)});
  const bb=await shot(pageB,({name,T})=>{__dbf.open(name);const n=Math.round(T*SR)+LEN,buf=new Float32Array(2*4096);let done=0;while(done<n){const m=Math.min(4096,n-done);for(let i=0;i<m;i++){const j=(done+i)%LEN;buf[2*i]=__dl[j];buf[2*i+1]=__dr[j]}__dbf.ingest(buf.subarray(0,2*m));done+=m}return new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))))});
  const safe=name.replace(/[^A-Z0-9]+/gi,'_');
  fs.writeFileSync(path.join(OUT,safe+'_approved.png'),Buffer.from(a.png.split(',')[1],'base64'));fs.writeFileSync(path.join(OUT,safe+'_app.png'),Buffer.from(bb.png.split(',')[1],'base64'));
  res.push({name,file:safe,errA:a.errs.slice(0,2),errB:bb.errs.slice(0,2)});console.log(name.padEnd(20),'drawn',bb.errs.length?'APP ERR '+bb.errs[0]:'',a.errs.length?'APPROVED ERR '+a.errs[0]:'')}
 fs.writeFileSync(path.join(OUT,'result.json'),JSON.stringify(res,null,1));await b.close()})();

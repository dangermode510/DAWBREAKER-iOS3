// What the host page does beyond drawing (dbface_host.js), in a browser: PRISM EQ's state both
// ways, a knob on a stepped parameter, the MIDI FX clock, the song's tempo, slot power.
// Usage: node behave.js <dir of the dbface_*.js set>
const {chromium}=require('playwright');const fs=require('fs'),path=require('path');
const [,,DIR]=process.argv;
const order=['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8','host'];
const html=`<!DOCTYPE html><html><head><style>html,body{margin:0}canvas{position:absolute}</style></head><body><canvas id="fc"></canvas><script>window.__posts=[];window.webkit={messageHandlers:{dbface:{postMessage:m=>window.__posts.push(JSON.parse(JSON.stringify(m)))}}}<\/script>${order.map(f=>'<script>'+fs.readFileSync(path.join(DIR,'dbface_'+f+'.js'),'utf8')+'<\/script>').join('')}</body></html>`;
(async()=>{const b=await chromium.launch();let bad=0;
 const page=async()=>{const p=await b.newPage({viewport:{width:1000,height:600}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent(html);await p.waitForFunction(()=>__posts.some(m=>m.t==='ready'));return{p,errs}};
 const ok=(c,m)=>{if(!c){bad++;console.log('  FAIL '+m)}};
 // PRISM EQ
 {const{p,errs}=await page();const r=await p.evaluate(()=>{__dbf.open('PRISM EQ');const F=FACES.find(f=>f.name==='PRISM EQ');
   const band=(s,f,g)=>({s,used:1,on:1,sh:0,f,g,q:1,sl:24,pl:0,dy:0,rg:-6,th:-30,ex:0,sp:0,rs:0,dn:50});
   __posts.length=0;
   __dbf.state({bands:[band(3,200,4),band(7,5000,-2)],phase:2,res:3,chr:0,an:2,ares:1,spd:1,arg:0,tlt:0,rng:24,piano:0,gq:0,ag:0,inv:1,solo:null,k:{ATTACK:40,RELEASE:500,SCALE:120,OUTPUT:-3,PAN:-50}});
   const after={n:F.E.bands.length,f:F.E.bands[1].f,phase:F.E.phase,rng:F.E.rng,out:F.g('OUTPUT'),pan:F.g('PAN'),quiet:__posts.filter(m=>m.t==='state').length};
   // a touch: a band moved inside a gesture is posted, with its slot
   const fc=document.getElementById('fc'),ev=(t,x,y)=>fc.dispatchEvent(new PointerEvent(t,{pointerId:1,clientX:x,clientY:y,bubbles:true}));
   ev('pointerdown',1,1);F.E.bands[0].g=9;ev('pointerup',1,1);
   const st=__posts.filter(m=>m.t==='state').pop();
   return{after,st:st&&{n:st.e.bands.length,g:st.e.bands[0].g,s:st.e.bands[0].s,out:st.e.k.OUTPUT},order:__posts.map(m=>m.t).join(',')}});
  ok(r.after.n===2&&r.after.f===5000&&r.after.phase===2&&r.after.rng===24,'PRISM EQ: the plug-in\'s bands and modes reach the face '+JSON.stringify(r.after));
  ok(Math.abs(r.after.out+3)<1e-6&&Math.abs(r.after.pan+50)<1e-6,'PRISM EQ: OUTPUT and PAN knobs show the plug-in\'s values');
  ok(r.after.quiet===0,'PRISM EQ: the plug-in\'s own state is never sent back');
  ok(r.st&&r.st.n===2&&r.st.g===9&&r.st.s===3&&Math.abs(r.st.out+3)<1e-6,'PRISM EQ: a touch sends the bands with their slots '+JSON.stringify(r.st));
  ok(/begin.*state.*end/.test(r.order),'PRISM EQ: the change lands inside the touch ('+r.order+')');
  ok(!errs.length,'PRISM EQ: no script errors '+errs[0]);await p.close()}
 // a knob on a stepped parameter, the clock, the tempo, slot power
 {const{p,errs}=await page();const r=await p.evaluate(async()=>{__dbf.open('GROOVE');const F=FACES.find(f=>f.name==='GROOVE');
   __dbf.bind({TIMING:{lo:0,hi:2,d:0,v:1,sc:1,lg:false,o:['OFF','1 BAR','2 BARS']}});const j=F.ix['TIMING'],p0=F.P[j];
   const named=show(p0,F.n[j]);
   const t0=S.t;__dbf.tempo(90);__dbf.idle(32000);await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
   const clock={dt:S.t-t0,b:S.b,t:S.t};
   __posts.length=0;__dbf.slot(true,1);F.off=false;F.stale=true;
   const fc=document.getElementById('fc'),ev=(t)=>fc.dispatchEvent(new PointerEvent(t,{pointerId:1,clientX:1,clientY:1,bubbles:true}));ev('pointerdown');ev('pointerup');
   return{named,clock,off:__posts.filter(m=>m.t==='off').map(m=>m.v)}});
  ok(r.named==='1 BAR','a knob on a stepped parameter reads the step\'s name (got '+r.named+')');
  ok(Math.abs(r.clock.dt-1)<0.01,'a MIDI FX face\'s clock runs on idle samples (moved '+r.clock.dt.toFixed(3)+' s)');
  ok(Math.abs(r.clock.b-r.clock.t*1.5)<1e-6,'beat-timed drawing runs at the song\'s tempo');
  ok(r.off.length===1&&r.off[0]===false,'the face\'s power key reaches the slot '+JSON.stringify(r.off));
  ok(!errs.length,'no script errors '+errs[0]);await p.close()}
 await b.close();console.log('pluginfaces host: '+(bad?bad+' failed':'passed'));process.exit(bad?1:0)})();

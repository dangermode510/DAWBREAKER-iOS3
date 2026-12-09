// What the host page does beyond drawing (dbface_host.js), in a browser: PRISM EQ's state both
// ways, a knob on a stepped parameter, the MIDI FX clock, the song's tempo, slot power.
// Usage: node behave.js <dir of the dbface_*.js set>
const {chromium}=require('playwright');const fs=require('fs'),path=require('path');
const [,,DIR]=process.argv;
const order=['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8','host'];
const html=`<!DOCTYPE html><html><head><style>html,body{margin:0}canvas{position:absolute}</style></head><body><canvas id="fc"></canvas><script>window.__posts=[];window.__last=null;window.webkit={messageHandlers:{dbface:{postMessage:m=>window.__posts.push(JSON.parse(JSON.stringify(m)))}}}<\/script>${order.map(f=>'<script>'+fs.readFileSync(path.join(DIR,'dbface_'+f+'.js'),'utf8')+'<\/script>').join('')}</body></html>`;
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
 // PRISM EQ: one real tap on an empty display adds one band, inside the touch, sent with its frequency
 {const{p,errs}=await page();await p.evaluate(()=>{__dbf.open('PRISM EQ');__dbf.state({bands:[],phase:0,res:1,chr:0,an:3,ares:2,spd:3,arg:1,tlt:3,rng:12,piano:0,gq:0,ag:0,inv:0,solo:null,k:{ATTACK:15,RELEASE:150,SCALE:100,OUTPUT:0,PAN:0}});__posts.length=0});
  await p.waitForTimeout(100);
  const at=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='PRISM EQ'),h=F.hits.find(z=>z.ptr),r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW;return{x:r.left+(h.x+h.w*.4)*k,y:r.top+(h.y+h.h*.3)*k}});
  await p.mouse.click(at.x,at.y);await p.waitForTimeout(50);
  const r=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='PRISM EQ');const st=__posts.filter(m=>m.t==='state').pop();return{n:F.E.bands.length,sent:st&&st.e.bands.length,order:__posts.map(m=>m.t).join(',')}});
  ok(r.n===1&&r.sent===1,'PRISM EQ: one tap adds one band and sends it '+JSON.stringify(r));
  await p.mouse.click(at.x+200,at.y+40);await p.waitForTimeout(50);
  const n2=await p.evaluate(()=>FACES.find(f=>f.name==='PRISM EQ').E.bands.length);
  ok(n2===2,'PRISM EQ: a second tap elsewhere adds a second band (got '+n2+')');
  ok(!errs.length,'PRISM EQ taps: no script errors '+errs[0]);await p.close()}
 // screens that set parameters: DOWNSHIFT's gear stick, a crossover, TAPGRID's pads and tap panel, DETONATOR's steps
 {const{p,errs}=await page();
  const open=async(n,bind)=>{await p.evaluate(([n,bind])=>{__dbf.open(n);__dbf.bind(bind);window.__last=n;__posts.length=0},[n,bind]);await p.waitForTimeout(80)};
  const box=pick=>p.evaluate(pick=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name===window.__last);const it=F.items.find(it=>it.t==='s'&&(pick===''?!it.title&&!it.tabs:it.title===pick));return{x:r.left+it.x*k,y:r.top+it.y*k,w:it.w,h:it.h,ty:it.ty||6,k}},pick);
  const drag=async pts=>{await p.mouse.move(pts[0][0],pts[0][1]);await p.mouse.down();for(const q of pts.slice(1))await p.mouse.move(q[0],q[1],{steps:4});await p.mouse.up();await p.waitForTimeout(40)};
  const sets=l=>p.evaluate(l=>__posts.filter(m=>m.t==='set'&&m.l===l).map(m=>m.v),l);
  // DOWNSHIFT: from 1.5× (top slot) across the gate and down into 4× (right slot)
  await open('DOWNSHIFT',{GEAR:{lo:0,hi:2,d:1,v:0,sc:1,lg:false,o:['1.5×','2×','4×']}});
  {const b=await box(''),W0=b.w-12,H0=b.h-12,y1=H0*.36,py=y1+10,ph=H0-py-6,at=(x,y)=>[b.x+(6+x)*b.k,b.y+(6+y)*b.k];
   await drag([at(W0/2,py+ph*.2),at(W0/2,py+ph/2),at(W0/2+W0*.28,py+ph/2),at(W0/2+W0*.28,py+ph*.8)]);
   const g=await sets('GEAR');ok(g.length&&g[g.length-1]===2,'DOWNSHIFT: dragging the gear stick into the 4× slot sets GEAR '+JSON.stringify(g))}
  // QUADPRESS: drag the middle crossover to the right
  await open('QUADPRESS',{X1:{lo:30,hi:1000,d:120,v:120,sc:1,lg:true},X2:{lo:150,hi:6000,d:1000,v:1000,sc:1,lg:true},X3:{lo:1000,hi:16000,d:5000,v:5000,sc:1,lg:true}});
  {const b=await box('Bands'),pw=b.w-12-40,x=hzU=>b.x+(6+32+hzU*pw)*b.k,u=await p.evaluate(()=>hzU(1000)),y=b.y+b.h*.5*b.k;
   await drag([[x(u),y],[x(u)+60*b.k,y]]);const v=await sets('X2');
   ok(v.length&&v[v.length-1]>1300&&v[v.length-1]<5000,'QUADPRESS: dragging a crossover moves it (X2 '+JSON.stringify(v.slice(-1))+')');
   await p.mouse.click(x(.95),y);const qb=await p.evaluate(()=>FACES.find(f=>f.name==='QUADPRESS').tab.qb);
   ok(qb===3,'QUADPRESS: tapping a band picks it in the panel (got '+qb+')')}
  // TAPGRID: tap the third pad, then turn the panel's LEVEL: the third tap's level moves
  const tb={TAPS:{lo:1,hi:26,d:4,v:4,sc:1,lg:false},TAP:{lo:1,hi:26,d:1,v:1,sc:1,lg:false}};for(let t=1;t<=26;t++)tb['T'+t+' LEVEL']={lo:-60,hi:6,d:-3,v:-3*t,sc:1,lg:false};
  await open('TAPGRID',tb);
  {const b=await box('Taps'),W0=b.w-12,cw=(W0-4)/13,hh=(b.h-b.ty-6)/2-4;await p.mouse.click(b.x+(6+2+cw*2.5)*b.k,b.y+(b.ty+2+hh/2)*b.k);await p.waitForTimeout(40);
   const tap=await sets('TAP');ok(tap.length&&tap[tap.length-1]===3,'TAPGRID: tapping a pad picks that tap '+JSON.stringify(tap));
   const shown=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='TAPGRID');return F.g('LEVEL')});ok(Math.abs(shown+9)<.01,'TAPGRID: the panel LEVEL shows the picked tap\'s level (got '+shown+')');
   await p.evaluate(()=>{const F=FACES.find(f=>f.name==='TAPGRID');F.stale=true});await p.waitForTimeout(40);
   const kb=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name==='TAPGRID'),h=F.hits.find(z=>z.j===F.ix.LEVEL);return h&&{x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k}});
   ok(!!kb,'TAPGRID: the panel has a LEVEL knob');if(kb){await drag([[kb.x,kb.y],[kb.x,kb.y-80]]);const lv=await sets('T3 LEVEL');ok(lv.length&&lv[lv.length-1]>-9,'TAPGRID: turning LEVEL sets the picked tap\'s level '+JSON.stringify(lv.slice(-1)))}}
  // DETONATOR: the plug-in's steps reach the lanes; drawing a step sends it
  const db={};for(const l of['FILTER','DRIVE','PAN','GATE'])for(let i=1;i<=16;i++)db[l+' STEP '+i]={lo:l==='PAN'?-100:0,hi:100,d:0,v:l==='FILTER'&&i===3?60:0,sc:1,lg:false};
  await open('DETONATOR',db);
  {const s3=await p.evaluate(()=>FACES.find(f=>f.name==='DETONATOR').E.s[0][2]);ok(Math.abs(s3-.6)<1e-6,'DETONATOR: the plug-in\'s steps reach the lanes (got '+s3+')');
   const b=await box('Drag to set steps. Tap a lane’s name to turn it on.'),iw=b.w-12,ih=b.h-34,cw=(iw-84-4)/16,x=b.x+(6+84+cw*2.5)*b.k;
   await drag([[x,b.y+(28+ih/4*.5)*b.k],[x,b.y+(28+10)*b.k]]);const v=await sets('FILTER STEP 3');ok(v.length&&v[v.length-1]>90,'DETONATOR: drawing a step sends it '+JSON.stringify(v.slice(-1)));
   await p.evaluate(()=>__dbf.values({'PAN STEP 2':-40}));const pn=await p.evaluate(()=>FACES.find(f=>f.name==='DETONATOR').E.s[2][1]);ok(Math.abs(pn+.4)<1e-6,'DETONATOR: a step changed by the plug-in shows on the lane (got '+pn+')')}
  ok(!errs.length,'screens: no script errors '+errs[0]);await p.close()}
 // every face: a press, drag and release on each of its touch areas runs without a script error
 {const{p,errs}=await page();const names=await p.evaluate(()=>FACES.map(f=>f.name));const bad1=[];let swept=0;
  for(const n of names){await p.evaluate(n=>{__dbf.open(n);window.__last=n;__dbf.idle(320)},n);await p.waitForTimeout(40);
   const spots=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW;const F=FACES.find(f=>f.name===window.__last);return(F&&F.hits||[]).filter(z=>z.ptr||z.sd).slice(0,3).map(h=>({x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k}))});
   swept+=spots.length;for(const s of spots){const before=errs.length;await p.mouse.move(s.x,s.y);await p.mouse.down();await p.mouse.move(s.x+30,s.y-20,{steps:3});await p.mouse.up();await p.mouse.click(s.x,s.y);await p.mouse.dblclick(s.x+10,s.y+10);if(errs.length>before)bad1.push(n+': '+errs[errs.length-1])}}
  ok(swept>=10,'touch sweep reached the faces (areas: '+swept+')');ok(!bad1.length,'touch areas run without script errors: '+bad1.slice(0,3).join(' | '));await p.close()}
 await b.close();console.log('pluginfaces host: '+(bad?bad+' failed':'passed'));process.exit(bad?1:0)})();

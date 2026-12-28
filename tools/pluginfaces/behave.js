// What the host page does beyond drawing (dbface_host.js), in a browser: PRISM EQ's state both
// ways, a knob on a stepped parameter, the MIDI FX clock, the song's tempo, slot power.
// Usage: node behave.js <dir of the dbface_*.js set>
const {chromium}=require('playwright');const fs=require('fs'),path=require('path');
// The old PRISM canvas is retained as an explicit diagnostic. Production PRISM
// is a dedicated native instance, tested by nativefaces, prism and prismcontrols.
const shippedOnly=process.argv.includes('--shipped-web');
const reachable=shippedOnly?JSON.parse(process.env.PLUGINFACES_SHIPPED_NAMES||'null'):null;
if(shippedOnly&&(!Array.isArray(reachable)||!reachable.length))throw Error('Missing actual shipped web route inventory');
const active=n=>!shippedOnly||reachable.includes(n);
const [,,DIR]=process.argv;
const order=['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8','rebuilt','hud','host'];
const html=`<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no"><style>html,body{margin:0;height:100%;overflow:hidden;background:transparent;-webkit-user-select:none;-webkit-touch-callout:none}canvas{position:absolute;touch-action:none}</style></head><body><canvas id="fc"></canvas><script>window.__posts=[];window.__last=null;window.webkit={messageHandlers:{dbface:{postMessage:m=>window.__posts.push(JSON.parse(JSON.stringify(m)))}}}<\/script>${order.map(f=>'<script>'+fs.readFileSync(path.join(DIR,'dbface_'+f+'.js'),'utf8')+'<\/script>').join('')}</body></html>`;
(async()=>{const b=await chromium.launch(process.env.WEB_DIAG_JITLESS?{args:['--js-flags=--jitless']}:{});let bad=0;
 const watchDrawing=p=>p.evaluate(()=>{window.__layoutFault=[];window.__sizeTrace=[];const sizes=()=>{const c=document.getElementById('fc'),r=c.getBoundingClientRect();return {SW,SH,iw:innerWidth,ih:innerHeight,cw:r.width,ch:r.height}};const oldOpen=__dbf.open;__dbf.open=function(...a){window.__sizeTrace.push(['before-open',sizes()]);const out=oldOpen.apply(this,a);window.__sizeTrace.push(['after-open',sizes()]);return out};window.addEventListener('resize',()=>window.__sizeTrace.push(['resize',sizes()]));const oldPlace=place;place=function(F,it,x,y,w,h){if(![x,y,w,h].every(Number.isFinite)&&window.__layoutFault.length<3){const r=document.getElementById('fc').getBoundingClientRect();window.__layoutFault.push({args:[x,y,w,h],title:it?.title,type:it?.t,weights:it?.k?.map(q=>q[0]),SW,SH,iw:innerWidth,ih:innerHeight,canvas:[r.width,r.height],sizeTrace:window.__sizeTrace.slice(-6),stack:new Error('invalid place bounds').stack})}return oldPlace(F,it,x,y,w,h)};window.__gradientFault=[];const f=CanvasRenderingContext2D.prototype.createLinearGradient;CanvasRenderingContext2D.prototype.createLinearGradient=function(...args){if(args.some(v=>!Number.isFinite(v))&&window.__gradientFault.length<3)window.__gradientFault.push({args,stack:new Error('non-finite drawing coordinate').stack});return f.apply(this,args)}});
 const page=async()=>{const p=await b.newPage({viewport:{width:1000,height:600}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent(html);await p.waitForFunction(()=>__posts.some(m=>m.t==='ready'));await watchDrawing(p);return{p,errs}};
 const ok=(c,m)=>{if(!c){bad++;console.log('  FAIL '+m)}};
 if (shippedOnly) console.log('Production canvas fallback routes: '+reachable.join(', ')+'; retired face diagnostics remain strict opt-in.');
 if(shippedOnly){const{p}=await page();const allocation=await p.evaluate(()=>{const leaf=()=>({t:'s'}),cases=[C([1,leaf()],[.5,leaf()]),R([NaN,leaf()],[0,leaf()],[Infinity,leaf()]),C([900,leaf()],[2,leaf()]),R([180,leaf()],[130,leaf()])];return cases.map((layout,i)=>{const F={items:[]};place(F,layout,16,38,200,140);return{valid:F.items.length===layout.k.length&&F.items.every(q=>[q.x,q.y,q.w,q.h].every(Number.isFinite)&&q.w>=0&&q.h>=0&&q.x>=16&&q.y>=38&&q.x+q.w<=216.000001&&q.y+q.h<=178.000001),rects:F.items.map(q=>[q.x,q.y,q.w,q.h]),i}})});ok(allocation.every(c=>c.valid),'layout finite shares: '+JSON.stringify(allocation));ok(Math.abs(allocation[0].rects[0][3]-131*2/3)<1e-8,'valid layout weighted geometry remains exact');await p.close()}
 if (!shippedOnly) for (const viewport of [{width:1000,height:600},{width:760,height:520}]) {
   const {p,errs}=await page();
   try { await require('./prism_hud')(p,viewport); ok(!errs.length,'PRISM HUD page errors '+errs[0]); }
   catch (error) { ok(false,'PRISM HUD at '+viewport.width+'px: '+error.stack); }
   finally { await p.close(); }
 }
 if (process.argv.includes('--prism-hud')) {
   await b.close(); console.log('PRISM HUD: '+(bad?'failed':'passed')); process.exitCode=bad?1:0; return;
 }
 // Insta-Master's hand (__dbf.hand): FINISHER turns to the page and HUD section of the control
 // the hand is on (a control on one page only; one on several stays on the page shown), rings it,
 // and lets go on null.
 if(active('FINISHER')) {const{p,errs}=await page();await p.evaluate(()=>__dbf.open('FINISHER'));
  await p.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
  const r=await p.evaluate(async()=>{const F=FACES.find(f=>f.name==='FINISHER'),out=[];
   const labs=it=>!it?[]:(it.t==='r'||it.t==='c')?it.k.flatMap(k=>labs(k[1])):(it.labs||[]).map(s=>LB(s)[0]);
   const frame=()=>new Promise(res=>requestAnimationFrame(()=>requestAnimationFrame(res)));
   for(let i=0;i<F.pages.length;i++){const all=labs(F.pages[i].l(F)).filter(l=>F.ix[l]!=null&&F.pages.filter(p=>labs(p.l(F)).includes(l)).length===1);if(!all.length)continue;
    for(const l of [all[0],all[all.length-1]]){F.pg=(i+1)%F.pages.length;__dbf.hand(l);await frame();
     const secs=hudSections(F,F.pages[F.pg].l(F)),sec=secs[F.hs.hudSec],j=F.ix[l];
     const big=F.items.filter(x=>x.t==='s').reduce((a,b)=>!a||b.w*b.h>a.w*a.h?b:a,null);
     out.push({l,page:F.pg===i,sec:!!sec&&sec.items.some(q=>q.j===j),hand:F.hand===j})}}
   __dbf.hand(null);await frame();return{out,let:F.hand===-1}});
  for(const o of r.out){ok(o.page,'FINISHER hand: '+o.l+' turns to its page');ok(o.sec,'FINISHER hand: '+o.l+' opens its section');ok(o.hand,'FINISHER hand: '+o.l+' ringed')}
  ok(r.out.length>=8,'FINISHER hand: tried on every page ('+r.out.length+' controls)');ok(r.let,'FINISHER hand: lets go');ok(!errs.length,'FINISHER hand: no script errors '+errs[0]);
  await p.close()}
 // SUPER SAMPLER: the pre and post spectra must follow separate audio streams.
 if(active('SUPER SAMPLER')) {const{p,errs}=await page();const r=await p.evaluate(async()=>{
   __dbf.open('SUPER SAMPLER');const F=FACES.find(f=>f.name==='SUPER SAMPLER');
   F.pg=F.pages.findIndex(x=>x.t==='Spectrum');
   const tone=hz=>{const a=new Float32Array(8192);for(let i=0;i<4096;i++){
     const s=.5*Math.sin(2*Math.PI*hz*i/32000);a[2*i]=s;a[2*i+1]=s;
   }const u=new Uint8Array(a.buffer);let b='';for(const x of u)b+=String.fromCharCode(x);return btoa(b)};
   __dbf.output(tone(2000));__dbf.feed(tone(1000));
   await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
   const post=__dbf.postSpectrum(),bin=hz=>Math.min(127,Math.floor(hzU(hz)*128))   /* post bin b spans uHz(b/128)…uHz((b+1)/128) */;
   return{page:F.pg,pre1:S.at(hzU(1000)),pre2:S.at(hzU(2000)),post1:post[bin(1000)],post2:post[bin(2000)]};
  });
  ok(r.page>=0&&r.pre1>r.pre2+.1&&r.post2>r.post1+.1,
     'SUPER SAMPLER: separate pre/post tones appear at their own frequencies '+JSON.stringify(r));
  const ab=await p.evaluate(()=>{__posts.length=0;__dbf.compare(true);
   const fc=document.getElementById('fc'),r=fc.getBoundingClientRect(),k=r.width/SW;
   const ev=t=>fc.dispatchEvent(new PointerEvent(t,{pointerId:3,clientX:r.left+824*k,clientY:r.top+39*k,bubbles:true}));
   ev('pointerdown');ev('pointerup');return{onB:FACES.find(f=>f.name==='SUPER SAMPLER').ab,
    messages:__posts.map(x=>x.t)};
  });
  // HUD faces have no A/B key of their own (the plug-in window's bar has it): the session's A/B
  // state still reaches the face, and a tap where the old key sat sends no compare.
  ok(ab.onB===true&&!ab.messages.includes('compare'),
     'SUPER SAMPLER: A/B lives in the window bar, not on the face '+JSON.stringify(ab));
  ok(!errs.length,'SUPER SAMPLER spectrum: no script errors '+errs[0]);await p.close()}
 // Legacy PRISM EQ bridge (strict diagnostic).
 if (!shippedOnly) {const{p,errs}=await page();const r=await p.evaluate(()=>{__dbf.open('PRISM EQ');const F=FACES.find(f=>f.name==='PRISM EQ');
   const band=(s,f,g)=>({s,used:1,on:1,sh:0,f,g,q:1,sl:24,pl:0,dy:0,rg:-6,th:-30,ex:0,sp:0,rs:0,dn:50});
   __posts.length=0;
   __dbf.state({bands:[band(3,200,4),band(7,5000,-2)],phase:2,res:3,chr:0,an:2,ares:1,spd:1,arg:0,tlt:0,rng:24,piano:0,gq:0,ag:0,inv:1,solo:null,k:{SCALE:120,OUTPUT:-3,PAN:-50}});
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
 if(active('GROOVE')) {const{p,errs}=await page();const r=await p.evaluate(async()=>{__dbf.open('GROOVE');const F=FACES.find(f=>f.name==='GROOVE');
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
 // PRISM EQ: a single tap on an empty display adds nothing; a double tap adds one band, sent with its frequency;
 // with a band's HUD open a single tap on the display closes it
 if (!shippedOnly) {const{p,errs}=await page();await p.evaluate(()=>{__dbf.open('PRISM EQ');__dbf.state({bands:[],phase:0,res:1,chr:0,an:3,ares:2,spd:3,arg:1,tlt:3,rng:12,piano:0,gq:0,ag:0,inv:0,solo:null,k:{SCALE:100,OUTPUT:0,PAN:0}});__posts.length=0});
  await p.waitForTimeout(100);
  const at=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='PRISM EQ'),h=F.hits.find(z=>z.ptr),r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW;return{x:r.left+(h.x+h.w*.4)*k,y:r.top+(h.y+h.h*.3)*k}});
  await p.mouse.click(at.x,at.y);await p.waitForTimeout(400);
  ok(await p.evaluate(()=>FACES.find(f=>f.name==='PRISM EQ').E.bands.length)===0,'PRISM EQ: a single tap adds no band');
  await p.mouse.dblclick(at.x,at.y);await p.waitForTimeout(50);
  const r=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='PRISM EQ');const st=__posts.filter(m=>m.t==='state').pop();return{n:F.E.bands.length,sent:st&&st.e.bands.length,order:__posts.map(m=>m.t).join(',')}});
  ok(r.n===1&&r.sent===1,'PRISM EQ: a double tap adds one band and sends it '+JSON.stringify(r));
  await p.mouse.click(at.x+200,at.y+40);await p.waitForTimeout(50);
  const afterCard=await p.evaluate(()=>FACES.find(f=>f.name==='PRISM EQ').E.bands.length);
  ok(afterCard===1,'PRISM EQ: tapping the floating card keeps one band');
  await p.mouse.click(at.x+200,at.y-30);await p.waitForTimeout(400);
  const closed=await p.evaluate(()=>{const E=FACES.find(f=>f.name==='PRISM EQ').E;return[E.bands.length,E.sel]});
  ok(closed[0]===1&&closed[1]===-1,'PRISM EQ: a single tap on the display closes the HUD and adds nothing '+JSON.stringify(closed));
  await p.mouse.dblclick(at.x+200,at.y-30);await p.waitForTimeout(50);
  const n2=await p.evaluate(()=>FACES.find(f=>f.name==='PRISM EQ').E.bands.length);
  ok(n2===2,'PRISM EQ: a double tap elsewhere adds a second band (got '+n2+')');
  ok(!errs.length,'PRISM EQ taps: no script errors '+errs[0]);await p.close()}
 // PRISM EQ's instances panel (bottom bar key, slide-up list, Open, the app's feed): tools/pluginfaces/prism_hud.js
 // screens that set parameters: DOWNSHIFT's gear stick, a crossover, TAPGRID's pads and tap panel, DETONATOR's steps
 {const{p,errs}=await page();
  const open=async(n,bind)=>{await p.evaluate(([n,bind])=>{__dbf.open(n);__dbf.bind(bind);window.__last=n;__posts.length=0},[n,bind]);await p.waitForTimeout(80)};
  const box=pick=>p.evaluate(pick=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name===window.__last);const it=F.items.find(it=>it.t==='s'&&(pick===''?!it.title&&!it.tabs:it.title===pick));return{x:r.left+it.x*k,y:r.top+it.y*k,w:it.w,h:it.h,ty:it.ty||6,k}},pick);
  const drag=async pts=>{await p.mouse.move(pts[0][0],pts[0][1]);await p.mouse.down();for(const q of pts.slice(1))await p.mouse.move(q[0],q[1],{steps:4});await p.mouse.up();await p.waitForTimeout(40)};
  const sets=l=>p.evaluate(l=>__posts.filter(m=>m.t==='set'&&m.l===l).map(m=>m.v),l);
  if(active('DOWNSHIFT')){
  // DOWNSHIFT: from 1.5× (top slot) across the gate and down into 4× (right slot)
  await open('DOWNSHIFT',{GEAR:{lo:0,hi:2,d:1,v:0,sc:1,lg:false,o:['1.5×','2×','4×']}});
  {const b=await box(''),W0=b.w-12,H0=b.h-12,y1=H0*.36,py=y1+10,ph=H0-py-6,at=(x,y)=>[b.x+(6+x)*b.k,b.y+(6+y)*b.k];
   await drag([at(W0/2,py+ph*.2),at(W0/2,py+ph/2),at(W0/2+W0*.28,py+ph/2),at(W0/2+W0*.28,py+ph*.8)]);
   const g=await sets('GEAR');ok(g.length&&g[g.length-1]===2,'DOWNSHIFT: dragging the gear stick into the 4× slot sets GEAR '+JSON.stringify(g))}
  }
  if(active('QUADPRESS')){
  // QUADPRESS: drag the middle crossover to the right
  await open('QUADPRESS',{X1:{lo:30,hi:1000,d:120,v:120,sc:1,lg:true},X2:{lo:150,hi:6000,d:1000,v:1000,sc:1,lg:true},X3:{lo:1000,hi:16000,d:5000,v:5000,sc:1,lg:true}});
  {const b=await box('Bands'),pw=b.w-12-40,x=hzU=>b.x+(6+32+hzU*pw)*b.k,u=await p.evaluate(()=>hzU(1000)),y=b.y+b.h*.5*b.k;
   await drag([[x(u),y],[x(u)+60*b.k,y]]);const v=await sets('X2');
   ok(v.length&&v[v.length-1]>1300&&v[v.length-1]<5000,'QUADPRESS: dragging a crossover moves it (X2 '+JSON.stringify(v.slice(-1))+')');
   await p.mouse.click(x(.95),y);const qb=await p.evaluate(()=>FACES.find(f=>f.name==='QUADPRESS').tab.qb);
   ok(qb===3,'QUADPRESS: tapping a band picks it in the panel (got '+qb+')')}
  }
  if(active('TAPGRID')){
  // TAPGRID: tap the third pad, then turn the panel's LEVEL: the third tap's level moves
  const tb={TAPS:{lo:1,hi:26,d:4,v:4,sc:1,lg:false},TAP:{lo:1,hi:26,d:1,v:1,sc:1,lg:false}};for(let t=1;t<=26;t++)tb['T'+t+' LEVEL']={lo:-60,hi:6,d:-3,v:-3*t,sc:1,lg:false};
  await open('TAPGRID',tb);
  {const b=await box('Taps'),W0=b.w-12,cw=(W0-4)/13,hh=(b.h-b.ty-6)/2-4;await p.mouse.click(b.x+(6+2+cw*2.5)*b.k,b.y+(b.ty+2+hh/2)*b.k);await p.waitForTimeout(40);
   const tap=await sets('TAP');ok(tap.length&&tap[tap.length-1]===3,'TAPGRID: tapping a pad picks that tap '+JSON.stringify(tap));
   const shown=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='TAPGRID');return F.g('LEVEL')});ok(Math.abs(shown+9)<.01,'TAPGRID: the panel LEVEL shows the picked tap\'s level (got '+shown+')');
   await p.evaluate(()=>{const F=FACES.find(f=>f.name==='TAPGRID');F.stale=true});await p.waitForTimeout(40);
   // the tap's controls are the HUD's Tap section: open it from its tab in the slim bar
   const tt=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,h=FACES.find(f=>f.name==='TAPGRID').hits.find(z=>z.tab==='Tap');return h&&{x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k}});
   ok(!!tt,'TAPGRID: the slim bar has a Tap section tab');if(tt){await p.mouse.click(tt.x,tt.y);await p.waitForTimeout(80)}
   const kb=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name==='TAPGRID'),h=F.hits.concat(F.hudHits||[]).find(z=>z.j===F.ix.LEVEL||z.sj===F.ix.LEVEL);return h&&{x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k,slider:h.sj!=null}});
   ok(!!kb,'TAPGRID: the panel has a LEVEL knob');if(kb){await drag(kb.slider?[[kb.x,kb.y],[kb.x+80,kb.y]]:[[kb.x,kb.y],[kb.x,kb.y-80]]);const lv=await sets('T3 LEVEL');ok(lv.length&&lv[lv.length-1]>-9,'TAPGRID: turning LEVEL sets the picked tap\'s level '+JSON.stringify(lv.slice(-1)))}}
  }
  if(active('DETONATOR')){
  // DETONATOR: the plug-in's steps reach the lanes; drawing a step sends it
  const db={};for(const l of['FILTER','DRIVE','PAN','GATE'])for(let i=1;i<=16;i++)db[l+' STEP '+i]={lo:l==='PAN'?-100:0,hi:100,d:0,v:l==='FILTER'&&i===3?60:0,sc:1,lg:false};
  await open('DETONATOR',db);
  {const s3=await p.evaluate(()=>FACES.find(f=>f.name==='DETONATOR').E.s[0][2]);ok(Math.abs(s3-.6)<1e-6,'DETONATOR: the plug-in\'s steps reach the lanes (got '+s3+')');
   const b=await box('Drag to set steps. Tap a lane’s name to turn it on.'),iw=b.w-12,ih=b.h-34,cw=(iw-84-4)/16,x=b.x+(6+84+cw*2.5)*b.k;
   await drag([[x,b.y+(28+ih/4*.5)*b.k],[x,b.y+(28+10)*b.k]]);const v=await sets('FILTER STEP 3');ok(v.length&&v[v.length-1]>90,'DETONATOR: drawing a step sends it '+JSON.stringify(v.slice(-1)));
   await p.evaluate(()=>__dbf.values({'PAN STEP 2':-40}));const pn=await p.evaluate(()=>FACES.find(f=>f.name==='DETONATOR').E.s[2][1]);ok(Math.abs(pn+.4)<1e-6,'DETONATOR: a step changed by the plug-in shows on the lane (got '+pn+')')}
  }
  // keys that act once reach the plug-in (and the design's made-up results never do); the sidechain menu lists the tracks
  const press=async l=>{await p.evaluate(()=>{FACES.find(f=>f.name===window.__last).stale=true});await p.waitForTimeout(40);
   const at=await p.evaluate(l=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name===window.__last),h=F.hits.concat(F.hudHits||[]).find(z=>z.j===F.ix[l]);return h&&{x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k}},l);
   if(at){await p.mouse.click(at.x,at.y);await p.waitForTimeout(80);await p.evaluate(()=>{FACES.find(f=>f.name===window.__last).stale=true});await p.waitForTimeout(60)}return !!at};
  const acts=()=>p.evaluate(()=>__posts.filter(m=>m.t==='act').map(m=>m.a));
  if(active('LOCKSTEP')){
  await open('LOCKSTEP',{DELAY:{lo:-10,hi:10,d:0,v:0,sc:1,lg:false}});
  {const pr=await press('ANALYZE'),a=await acts(),d=await sets('DELAY');ok(pr&&a.includes('ANALYZE')&&!d.length,'LOCKSTEP: ANALYZE asks the plug-in and sets no made-up delay '+JSON.stringify({a,d}))
   await p.evaluate(()=>__dbf.keys('KEY',['None','Kick','Bass'],2));const o=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='LOCKSTEP');return F.P[F.ix.KEY].o.join('/')+' '+F.g('KEY')});
   ok(o==='None/Kick/Bass 2','LOCKSTEP: the KEY menu lists the song\'s tracks and shows the slot\'s key ('+o+')');
   await p.evaluate(()=>{const F=FACES.find(f=>f.name==='LOCKSTEP');__dbf.slot(false,1);F.n[F.ix.KEY]=.5;F.stale=true});await p.mouse.move(1,1);await p.mouse.down();await p.mouse.up();
   const k=await p.evaluate(()=>__posts.filter(m=>m.t==='key').map(m=>m.i));ok(k.length&&k[k.length-1]===1,'LOCKSTEP: picking a track in KEY keys the slot from it '+JSON.stringify(k))}
  }
  for(const[n,l]of[['LUFS METER','RESET'],['LEVEL METER','RESET PEAK · CLIP'],['OUTPOST','PING'],['I/O','PING']].filter(([n])=>active(n))){await open(n,{LATENCY:{lo:0,hi:19200,d:0,v:0,sc:1,lg:false}});const pr=await press(l),a=await acts(),lat=await sets('LATENCY');ok(pr&&a.includes(l)&&!lat.length,n+': '+l+' reaches the plug-in '+JSON.stringify(a))}
  // what the face draws that the song keeps: in from the song, out when a touch edits it
  const extras=()=>p.evaluate(()=>__posts.filter(m=>m.t==='extras').map(m=>m.x));
  const item=async t=>{const b=await box(t);return(u,v,l=0,top=0)=>[b.x+(6+l+u*(b.w-12-l))*b.k,b.y+(top+(1-v)*(b.h-top-6))*b.k]};
  await open('FRACTURE',{});
  {const steps=Array.from({length:16},(_,i)=>[i===0?3:0,100,1]).flat();await p.evaluate(x=>__dbf.extras(x),{p0:steps,p1:steps,p2:steps,p3:steps});
   const m0=await p.evaluate(()=>FACES.find(f=>f.name==='FRACTURE').E.p[0][0].m);ok(m0===3,'FRACTURE: the song\'s patterns reach the face (step 1 move '+m0+')');
   const b=await box('Paint moves, drag chances, tap ratchets'),iw=b.w-12,ih=b.h-34,cw=(iw-66)/16;await p.mouse.click(b.x+(72+cw*2.5)*b.k,b.y+(28+ih*.2)*b.k);await p.waitForTimeout(40);
   const x=await extras();ok(x.length===1&&x[0].p0&&x[0].p0[6]===1&&!x[0].p1,'FRACTURE: painting a step saves that pattern only '+JSON.stringify(x.map(Object.keys)))}
  if(active('TIMEBOMB')){
  await open('TIMEBOMB',{SLOT:{lo:0,hi:11,d:0,v:0,sc:1,lg:false,o:Array.from({length:12},(_,i)=>String(i+1))},'SLOT 1 TIME':{lo:0,hi:36,d:0,v:0,sc:1,lg:false},'SLOT 1 VOLUME':{lo:0,hi:36,d:0,v:7,sc:1,lg:false}});
  {const t0=[0,0,0,0,.5,.5,0,0,1,0,0,0],x0={};for(let s=0;s<12;s++){x0['t'+s]=t0;x0['v'+s]=[0,1,0,0,1,1,0,0]}await p.evaluate(x=>__dbf.extras(x),x0);
   const n=await p.evaluate(()=>FACES.find(f=>f.name==='TIMEBOMB').E.t[0].length);ok(n===3,'TIMEBOMB: the song\'s lines reach the face ('+n+' nodes)');
   const at=await item('Double-tap adds a point, double-tap a point removes it');await p.evaluate(()=>{const F=FACES.find(f=>f.name==='TIMEBOMB');F.tab.tb=0;F.stale=true});await p.waitForTimeout(40);
   const b=await box('Double-tap adds a point, double-tap a point removes it'),P=(u,v)=>[b.x+(6+44+u*(b.w-12-44))*b.k,b.y+(34+(1-v)*(b.h-34-6))*b.k];
   await drag([P(.5,.5),P(.5,.8)]);const x=await extras();ok(x.length===1&&x[0].t0&&Math.abs(x[0].t0[5]-.8)<.05&&Object.keys(x[0]).length===1,'TIMEBOMB: moving a point saves that line only '+JSON.stringify(x.map(Object.keys)));
   await p.evaluate(()=>{const F=FACES.find(f=>f.name==='TIMEBOMB');F.tab.tb=1;F.stale=true;__dbf.idle(32)});await p.waitForTimeout(60);const pat=await p.evaluate(()=>FACES.find(f=>f.name==='TIMEBOMB').g('PATTERN'));
   ok(pat===7,'TIMEBOMB: PATTERN shows the slot\'s factory VOLUME pattern (got '+pat+')');
   const s=await box('Scratch'),c=[s.x+s.w/2*s.k,s.y+s.h/2*s.k],r=Math.min(s.w,s.h)*.3*s.k;await drag([[c[0]+r,c[1]],[c[0],c[1]-r],[c[0]-r,c[1]]]);
   const jog=await p.evaluate(()=>__posts.filter(m=>m.t==='act'&&m.a==='JOG').map(m=>m.v));ok(jog.length>1&&jog.some(v=>v>0)&&jog[jog.length-1]===-1,'TIMEBOMB: the scratch wheel turns the sound back while held, then lets go '+JSON.stringify(jog.slice(-3).map(v=>+v.toFixed(2))))}
  }
  if(active('PULSE')){
  await open('PULSE',{'VOLUME SHAPE':{lo:0,hi:11,d:1,v:0,sc:1,lg:false,o:['DRAWN','DUCK','PUMP','GATE','STUTTER','RAMP UP','RAMP DOWN','TRIANGLE','SINE','SWELL','BOUNCE','STAIRS']}});
  {await p.evaluate(()=>__dbf.extras({l0:[0,0,0,0,.5,.5,0,0,1,1,0,0]}));await p.waitForTimeout(40);const b=await box('Draw the curve'),P=(u,v)=>[b.x+(6+u*(b.w-12))*b.k,b.y+(34+(1-v)*(b.h-34-6))*b.k];
   await drag([P(.5,.5),P(.5,.2)]);const x=await extras();ok(x.length===1&&x[0].l0&&x[0].pts0&&x[0].pts0.length===6&&Math.abs(x[0].pts0[3]-.2)<.05,'PULSE: drawing the curve saves it with the points it plays '+JSON.stringify(x[0]&&x[0].pts0))}
  }
  if(active('FINISHER')){
  // FINISHER's Import reference key asks for a file
  await open('FINISHER',{});await p.evaluate(()=>{const F=FACES.find(f=>f.name==='FINISHER');__dbf.note('mix.wav');F.stale=true});await p.waitForTimeout(40);
  {const at=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW;const F=FACES.find(f=>f.name==='FINISHER'),h=F.hits.find(z=>z.importKey)||{x:0,y:0,w:0,h:0};return{x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k,nt:F.right[1]}});await p.mouse.click(at.x,at.y);await p.waitForTimeout(40);
   const a=await acts();ok(a.includes('IMPORT AUDIO')&&at.nt==='mix.wav','FINISHER: Import reference asks for a file and the face names the reference '+JSON.stringify({a,nt:at.nt}))}
  }
  ok(!errs.length,'screens: no script errors '+errs[0]);await p.close()}
 // every face: a press, drag and release on each of its touch areas runs without a script error
 {const{p,errs}=await page();
  const names=(await p.evaluate(()=>FACES.map(f=>f.name))).filter(active);if(shippedOnly)ok(names.length===reachable.length&&reachable.every(n=>names.includes(n)), 'every reachable web face has a real canvas implementation');const bad1=[];let swept=0;
  for(const n of names){await p.evaluate(n=>{__dbf.open(n);window.__last=n;__dbf.idle(320)},n);await p.waitForTimeout(40);
   const spots=await p.evaluate(all=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW;const F=FACES.find(f=>f.name===window.__last);return(F&&F.hits||[]).filter(z=>z.ptr||z.sd).slice(0,all?undefined:3).map(h=>({x:r.left+(h.x+h.w/2)*k,y:r.top+(h.y+h.h/2)*k}))},shippedOnly);
   swept+=spots.length;for(const s of spots){const before=errs.length;await p.mouse.move(s.x,s.y);await p.mouse.down();await p.mouse.move(s.x+30,s.y-20,{steps:3});await p.mouse.up();await p.mouse.click(s.x,s.y);await p.mouse.dblclick(s.x+10,s.y+10);if(errs.length>before)bad1.push(n+': '+errs[errs.length-1])}}
  ok(swept>=(shippedOnly?1:10),'touch sweep reached the faces (areas: '+swept+')');ok(!bad1.length,'touch areas run without script errors: '+bad1.slice(0,3).join(' | '));await p.close()}
 // HUD faces (dbface_hud.js): every face but PRISM EQ and CONSOLE E is its screens plus one floating HUD. On each:
 // the HUD sits at the foot of its screen and inside it, never over the plate's slim bar; nothing says DAWBREAKER;
 // a ring turns with a drag, a switch flips with a tap, a slider follows the finger; More widens the HUD to the
 // right and every control behind it turns, flips or opens its menu where it is drawn;
 // ✕ closes the HUD and its tab in the slim bar opens it again; a tap on the screen moves the HUD under it.
 {let{p,errs}=await page();
  const monitor=()=>p.evaluate(()=>{const f=CanvasRenderingContext2D.prototype.fillText;window.__txt=new Set();CanvasRenderingContext2D.prototype.fillText=function(t,...a){window.__txt.add(String(t));return f.call(this,t,...a)}});
  await monitor();
  const names=(await p.evaluate(()=>FACES.filter(F=>F.sp&&!F.bare&&!HUD_SKIP.has(F.name)).map(F=>F.name))).filter(active);
  ok(shippedOnly?names.length===reachable.length:names.length>=78,'HUD faces: '+names.length);
  const at=(h,dx=.5,dy=.5)=>p.evaluate(([h,dx,dy])=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW;return{x:r.left+(h.x+h.w*dx)*k,y:r.top+(h.y+h.h*dy)*k}},[h,dx,dy]);
  const faults=[];let rings=0,pills=0,sliders=0,mores=0,moreCtl=0,menus=0;
  const hudState=()=>p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last);return {sec:F.hs?.hudSec,more:F.hs?.hudMore,menu:!!F.menu,pg:F.pg,gh:F.hs?.hudGeo,hits:(F.hudHits||[]).filter(h=>h.tab||h.hudMoreKey||h.hudClose).map(h=>({tab:h.tab,close:h.hudClose,more:h.hudMoreKey,x:h.x,y:h.y,w:h.w,h:h.h})),errors:__posts.filter(m=>m.t==='error').slice(-3),draw:window.__gradientFault,layout:window.__layoutFault,items:F.items.map(i=>[i.title,i.x,i.y,i.w,i.h,i.ty]),SW,SH}});
  const openActualHUD=async()=>{
   const current=()=>p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last);return {open:(F.hs?.hudSec??-1)>=0&&!!F.hudHits?.some(h=>h.hudClose),tabs:F.hits.filter(h=>h.tab).map(({x,y,w,h,tab,on})=>({x,y,w,h,tab,on}))}});
   const state=await current();if(state.open)return true;
   for(const tab of state.tabs){const a=await at(tab,.5,.2);await p.mouse.click(a.x,a.y);try{await p.waitForFunction(()=>{const F=FACES.find(f=>f.name===window.__last);return (F.hs?.hudSec??-1)>=0&&!!F.hudHits?.some(h=>h.hudClose)},null,{timeout:500});return true}catch{}}return false};
  for(const n of names){
   if(shippedOnly){const bridgeErrors=await p.evaluate(()=>__posts.filter(m=>m.t==='error'));ok(!errs.length&&!bridgeErrors.length,'previous isolated HUD page errors: '+JSON.stringify({errs,bridgeErrors}));await p.close();({p,errs}=await page());await monitor()}
   await p.evaluate(n=>{__dbf.open(n);window.__last=n;window.__txt.clear();__dbfRepaint()},n);await p.waitForTimeout(100);
   if(shippedOnly&&!await openActualHUD()){faults.push(n+': actual HUD tab does not open a contextual card '+JSON.stringify(await hudState()));continue}
   const s=await p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last),g=F.hs.hudGeo,big=F.items.filter(i=>i.t==='s').reduce((a,b)=>!a||b.w*b.h>a.w*a.h?b:a,null);
    const pick=f=>{const h=(F.hudHits||[]).find(f);return h&&{x:h.x,y:h.y,w:h.w,h:h.h,j:h.j??h.sj}};
    return{g,big:big&&{x:big.x,y:big.y,w:big.w,h:big.h},open:F.hs.hudSec,brand:[...window.__txt].some(t=>/DAWBREAKER/i.test(t)),
     ring:pick(h=>h.j!=null&&F.P[h.j].k==='k'&&h.h>60),pill:pick(h=>h.j!=null&&F.P[h.j].k==='t'),slider:pick(h=>h.sj!=null),
     more:pick(h=>h.hudMoreKey),close:pick(h=>h.hudClose),menu:pick(h=>h.j!=null&&F.P[h.j].k==='s'&&F.P[h.j].o.length>=3),tabs:F.hits.filter(h=>h.tab).length}});
   if(s.brand)faults.push(n+': DAWBREAKER is painted');
   {const pt=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name===window.__last);
     return[...(F.hudHits||[]).filter(h=>h.hudMoreKey||h.hudClose||h.barTab)].map(h=>Math.min(h.w,h.h)*k)});
    if(pt.some(v=>v<43.5))faults.push(n+': a HUD or bar key is under 44 pt for a finger ('+Math.min(...pt).toFixed(1)+')')}
   if(!s.g||s.open<0){faults.push(n+': no HUD');continue}
   const{g,big}=s;
   if(g.y+g.h>big.y+big.h-4||g.y+g.h<big.y+big.h-16||g.x<big.x+4||g.x+g.w>big.x+big.w-4)faults.push(n+': HUD not at the foot of its screen '+JSON.stringify({g,big}));
   if(g.y<48)faults.push(n+': HUD over the slim bar');
   const val=j=>p.evaluate(j=>FACES.find(f=>f.name===window.__last).n[j],j);
   if(s.ring){rings++;const a=await at(s.ring,.5,.6),v0=await val(s.ring.j);await p.mouse.move(a.x,a.y);await p.mouse.down();await p.mouse.move(a.x,a.y-50,{steps:4});await p.mouse.up();
    const v1=await val(s.ring.j);if(v1===v0&&v0<.999)faults.push(n+': ring drag left the value at '+v0)}
   if(s.slider){sliders++;const a=await at(s.slider,.9,.6);await p.mouse.click(a.x,a.y);const v=await val(s.slider.j);if(v<.7)faults.push(n+': slider did not follow the finger ('+v+')')}
   if(s.pill){pills++;const v0=await val(s.pill.j),a=await at(s.pill);await p.mouse.click(a.x,a.y);await p.waitForTimeout(30);const v1=await val(s.pill.j);
    const act=await p.evaluate(j=>!!FACES.find(f=>f.name===window.__last).P[j].act,s.pill.j);if(!act&&(v0>.5)===(v1>.5))faults.push(n+': switch did not flip')}
   if(shippedOnly&&s.menu){menus++;const b=await at(s.menu);await p.mouse.click(b.x,b.y);await p.waitForTimeout(60);if(!await p.evaluate(()=>!!FACES.find(f=>f.name===window.__last).menu))faults.push(n+': primary stepped menu did not open');else{await p.mouse.click(2,2);await p.waitForFunction(()=>!FACES.find(f=>f.name===window.__last).menu,null,{timeout:1000}).catch(()=>faults.push(n+': click outside did not dismiss the stepped menu '+JSON.stringify({menu:true})))}}
   if(s.more){mores++;const beforeMore=shippedOnly?await hudState():null;const a=await at(s.more);await p.mouse.click(a.x,a.y);await p.waitForTimeout(320);
    const m=await p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last),g=F.hs.hudGeo;return{SW,on:F.hs.hudMore,g,hits:F.hudHits.filter(h=>h.more).map(h=>({x:h.x,y:h.y,w:h.w,h:h.h,j:h.j??h.sj,s:h.sj!=null}))}});
    const g=m.g;
    if(!m.on||!(g.mw>0)||g.mx<g.x+g.cw-1||g.w<g.cw+g.mw-1)faults.push(n+': More did not widen the HUD to the right '+JSON.stringify({g,beforeMore,afterMore:shippedOnly?await hudState():null,a}));
    if(g.h!==g.ch||g.y!==s.g.y)faults.push(n+': More made the HUD taller '+JSON.stringify({open:s.g,more:g}));
    if(g.x<g.xc-1&&g.x+g.w<Math.min(big.x+big.w-14,m.SW-30))faults.push(n+': More moved the HUD left without need');
    if(g.y+g.h>big.y+big.h-4||g.x<16||g.x+g.w>m.SW-16)faults.push(n+': More spilled out of the plate '+JSON.stringify({g,big}));
    if(m.hits.some(h=>h.y<g.y-1||h.y+h.h>g.y+g.h+1||h.x<g.x+g.cw-1))faults.push(n+': a control behind More sits outside the part that slid out');
    if(!m.hits.length)faults.push(n+': nothing to touch behind More');
    /* every control behind More works where it is drawn: a value turns, a switch flips, a menu opens */
    for(const h of m.hits){const kind=await p.evaluate(j=>FACES.find(f=>f.name===window.__last).P[j].k,h.j),v0=await val(h.j);moreCtl++;
     if(kind==='k'){const b=await at(h,.5,.6);await p.mouse.move(b.x,b.y);await p.mouse.down();await p.mouse.move(b.x,b.y+(v0>.5?50:-50),{steps:4});await p.mouse.up();
      if(await val(h.j)===v0)faults.push(n+': More control '+h.j+' did not turn')}
     else if(kind==='t'){const b=await at(h);await p.mouse.click(b.x,b.y);await p.waitForTimeout(30);const act=await p.evaluate(j=>!!FACES.find(f=>f.name===window.__last).P[j].act,h.j);
      if(!act&&(await val(h.j)>.5)===(v0>.5))faults.push(n+': More switch '+h.j+' did not flip')}
     else{const b=await at(h);await p.mouse.click(b.x,b.y);await p.waitForTimeout(30);const mu=await p.evaluate(()=>!!FACES.find(f=>f.name===window.__last).menu);
      if(!mu)faults.push(n+': More menu '+h.j+' did not open');await p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last);F.menu=null;__dbfRepaint()});await p.waitForTimeout(30)}}
    await p.evaluate(()=>{FACES.find(f=>f.name===window.__last).hs.hudMore=0;__dbfRepaint()});await p.waitForTimeout(40)}
   // A control/menu can itself dismiss or replace its card. Select the visible section
   // through the real tab again to test the contextual close, never by forcing hudSec.
   if(shippedOnly&&!await openActualHUD()){faults.push(n+': contextual card cannot reopen for close test '+JSON.stringify(await hudState()));continue}
   const c=await p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last),h=F.hudHits.find(h=>h.hudClose);return h&&{x:h.x,y:h.y,w:h.w,h:h.h}});
   if(c){const a=await at(c);await p.mouse.click(a.x,a.y);await p.waitForTimeout(40);
    if(await p.evaluate(()=>FACES.find(f=>f.name===window.__last).hs.hudSec)!==-1)faults.push(n+': ✕ did not close the HUD');
    const t=await p.evaluate(()=>{const F=FACES.find(f=>f.name===window.__last),tb=F.hits.filter(h=>h.tab),h=tb.find(h=>h.on)||tb[0];return h&&{x:h.x,y:h.y,w:h.w,h:h.h}});
    if(t){const b=await at(t);await p.mouse.click(b.x,b.y);await p.waitForTimeout(40);if(await p.evaluate(()=>FACES.find(f=>f.name===window.__last).hs.hudSec)<0)faults.push(n+': its tab did not open the HUD again')}
    else faults.push(n+': no tab to open the HUD again')}
   else faults.push(n+': no ✕ on the HUD')}
  ok(shippedOnly?(rings+pills+sliders+moreCtl+menus>=names.length):(rings>40&&pills>20&&sliders>10&&mores>10&&moreCtl>40),'HUD controls reached: '+JSON.stringify({rings,pills,sliders,mores,moreCtl,menus}));
  ok(!faults.length,'HUD rules: '+faults.length+' faults: '+faults.slice(0,6).join(' | '));
  if(active('ECHO')){
  // a tap on a screen moves the HUD under it (ECHO's screen is wide enough to show it)
  await p.evaluate(()=>{__dbf.open('ECHO');window.__last='ECHO';__dbfRepaint()});await p.waitForTimeout(60);
  const mv=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='ECHO'),big=F.items.filter(i=>i.t==='s').reduce((a,b)=>!a||b.w*b.h>a.w*a.h?b:a,null);return{big:{x:big.x,y:big.y,w:big.w,h:big.h},g:F.hs.hudGeo}});
  const tx=mv.big.x+mv.big.w*.2,a=await at({x:tx,y:mv.big.y+20,w:0,h:0});await p.mouse.click(a.x,a.y);await p.waitForTimeout(60);
  const g2=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='ECHO');__dbfRepaint();return F.hs.hudGeo});
  await p.waitForTimeout(60);const g3=await p.evaluate(()=>FACES.find(f=>f.name==='ECHO').hs.hudGeo);
  ok(Math.abs(g3.x+g3.w/2-tx)<Math.abs(mv.g.x+mv.g.w/2-tx)-20,'ECHO: a tap on the screen moves the HUD under it '+JSON.stringify([tx,mv.g.x,g3.x]));
  }
  const finalBridgeErrors=shippedOnly?await p.evaluate(()=>__posts.filter(m=>m.t==='error')):[];ok(!errs.length&&!finalBridgeErrors.length,'HUD faces: no script errors '+JSON.stringify({errs,finalBridgeErrors}));await p.close()}
 // Any window shape: a wide or tall window gives every face more room (its screens and PRISM EQ's graph grow
 // with the window) at the same control size, with nothing outside the window and the HUD still at its foot.
 {const{p,errs}=await page();const faults=[];
  for(const[vw,vh]of[[1600,500],[700,800]]){await p.setViewportSize({width:vw,height:vh});await p.waitForTimeout(80);
   for(const n of(shippedOnly?reachable:['PRISM EQ','SUPER SAMPLER','ECHO','FINISHER','TAPGRID'])){await p.evaluate(n=>{__dbf.open(n);__dbfRepaint()},n);await p.waitForTimeout(80);
    const r=await p.evaluate(()=>{const c=document.getElementById('fc').getBoundingClientRect();return{SW,SH,cw:c.width,ch:c.height}});
    const it=await p.evaluate(n=>{const F=FACES.find(f=>f.name===n),s=F.items.filter(i=>i.t==='s'),big=s.reduce((a,b)=>!a||b.w*b.h>a.w*a.h?b:a,null),g=F.hs&&F.hs.hudGeo;
     return{big:big&&{x:big.x,y:big.y,w:big.w,h:big.h},out:s.some(i=>i.x<0||i.y<0||i.x+i.w>SW+1||i.y+i.h>SH+1),g}},n);
    if(Math.abs(r.cw-vw)>2||Math.abs(r.ch-vh)>2)faults.push(n+' '+vw+'x'+vh+': face does not fill the window '+JSON.stringify(r));
    if(Math.abs(r.SW/r.SH-vw/vh)>.01)faults.push(n+': layout is not the window\'s shape');
    if(it.out)faults.push(n+' '+vw+'x'+vh+': a screen spills outside the face');
    const grow=vw/vh>1.67?it.big.w/r.SW:it.big.h/r.SH;if(!(grow>.45))faults.push(n+' '+vw+'x'+vh+': its main screen did not grow with the window '+grow.toFixed(2));
    if(it.g&&it.g.y+it.g.h>it.big.y+it.big.h-4)faults.push(n+': HUD left its screen\'s foot')}}
  ok(!faults.length,'faces take any window shape: '+faults.slice(0,4).join(' | '));ok(!errs.length,'resize: no script errors '+errs[0]);await p.close()}
 // FRACTURE with finger touches (the iPad's input, canvas touch-action none as in the app's page): a tap changes a step, a drag paints across steps
 {const ctx=await b.newContext({viewport:{width:1000,height:600},hasTouch:true,isMobile:true}),p=await ctx.newPage(),errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent(html);await p.waitForFunction(()=>__posts.some(m=>m.t==='ready'));await watchDrawing(p);
  await p.evaluate(()=>{__dbf.open('FRACTURE');__dbf.bind({});const empty=Array.from({length:16},()=>[0,100,1]).flat();__dbf.extras({p0:empty,p1:empty,p2:empty,p3:empty});window.__touchTrace=[];const cv=document.getElementById('fc');for(const t of ['pointerdown','pointermove','pointerup','pointercancel'])cv.addEventListener(t,e=>window.__touchTrace.push([t,e.clientX,e.clientY,e.pointerId]));for(const t of ['pointerdown','pointermove','pointerup','pointercancel'])cv.addEventListener(t,e=>{const F=FACES.find(f=>f.name==='FRACTURE');window.__touchTrace.push(['state',F.st.fr&&{...F.st.fr}, F.E.p[0].map(c=>c.m).join(','),F.hs?.hudSec, F.hs?.hudX, __posts.filter(m=>m.t==='error').slice(-1)]);},false)});await p.waitForTimeout(100);
  const it=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name==='FRACTURE'),i=F.items.find(i=>i.t==='s'&&/^Paint/.test(i.title||''));return{x:r.left+i.x*k,y:r.top+i.y*k,w:i.w*k,h:i.h*k}});
  const row=()=>p.evaluate(()=>FACES.find(f=>f.name==='FRACTURE').E.p[0].slice(0,16).map(z=>z.m).join(','));
  const cdp=await ctx.newCDPSession(p),T=(type,x,y)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'?[]:[{x,y}]});
  const r0=await row();await T('touchStart',it.x+it.w*.3,it.y+it.h*.3);await T('touchEnd');await p.waitForTimeout(50);const r1=await row();
  await T('touchStart',it.x+it.w*.15,it.y+it.h*.25);for(let i=1;i<=40;i++){await T('touchMove',it.x+it.w*(.15+i*.0175),it.y+it.h*.25);await p.evaluate(()=>new Promise(r=>requestAnimationFrame(r)))}await T('touchEnd');await p.waitForTimeout(50);const r2=await row();
  const safe=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='FRACTURE'),screen=F.items.find(i=>i.ptr&&/^Paint/.test(i.title||'')),before=JSON.stringify(F.E.p);if(!screen)return false;screen.ptr.down(F,NaN,50,screen.w,screen.h);screen.ptr.move(F,Infinity,50,screen.w,screen.h);screen.ptr.up(F);screen.ptr.down(F,-10,50,screen.w,screen.h);screen.ptr.move(F,screen.w+100,50,screen.w,screen.h);screen.ptr.up(F);return before===JSON.stringify(F.E.p)});
  ok(safe,'FRACTURE touch: invalid geometry and off-edge presses do not mutate any pattern');
  const changed=(a,b)=>a.split(',').filter((v,i)=>v!==b.split(',')[i]).length;
  ok(changed(r0,r1)===1,'FRACTURE touch: a finger tap changes one step '+r0+' → '+r1);
  const trace=await p.evaluate(()=>window.__touchTrace);const drawFault=await p.evaluate(()=>({draw:window.__gradientFault,layout:window.__layoutFault,SW,SH,items:FACES.find(f=>f.name==='FRACTURE').items.map(i=>[i.title,i.x,i.y,i.w,i.h,i.ty])}));ok(changed(r1,r2)>=8,'FRACTURE touch: a finger drag paints across the steps '+r1+' → '+r2+' actual pointer events '+JSON.stringify({events:trace.slice(0,18).concat(trace.slice(-8)),drawFault}));
  ok(!errs.length,'FRACTURE touch: no script errors '+errs[0]);ok(!drawFault.draw.length&&!drawFault.layout.length,'FRACTURE touch: no non-finite drawing '+JSON.stringify(drawFault));await ctx.close()}
 // COLOR GLOW with finger touches: each band line follows the finger; up and down between the lines sets that band's DRIVE
 {const ctx=await b.newContext({viewport:{width:1250,height:750},hasTouch:true,isMobile:true}),p=await ctx.newPage(),errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent(html.replace('canvas{position:absolute}','canvas{position:absolute;touch-action:none}'));await p.waitForFunction(()=>__posts.some(m=>m.t==='ready'));
  await p.evaluate(()=>{__dbf.open('COLOR GLOW');__dbf.bind({'LOW XOVER':{lo:60,hi:600,d:200,v:200,sc:1,lg:true},'HIGH XOVER':{lo:1500,hi:12000,d:4000,v:4000,sc:1,lg:true},'MID DRIVE':{lo:0,hi:10,d:5,v:5,sc:1,lg:false}});__posts.length=0});await p.waitForTimeout(100);
  const L=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name==='COLOR GLOW'),i=F.items.find(i=>i.t==='s'&&i.title==='Bands'),pw=i.w-12-32-8,X=f=>r.left+(i.x+6+32+hzU(f)*pw)*k;return{lo:X(F.g('LOW XOVER')),hi:X(F.g('HIGH XOVER')),at500:X(500),y:r.top+(i.y+i.h/2)*k}});
  const cdp=await ctx.newCDPSession(p),T=(type,x,y)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'?[]:[{x,y}]});
  await T('touchStart',L.lo,L.y);for(let i=1;i<=12;i++)await T('touchMove',L.lo+(L.at500-L.lo)*i/12,L.y);await T('touchEnd');
  const mid=(L.at500+L.hi)/2;await T('touchStart',mid,L.y);for(let i=1;i<=8;i++)await T('touchMove',mid,L.y-i*8);await T('touchEnd');await p.waitForTimeout(60);
  const r=await p.evaluate(()=>{const F=FACES.find(f=>f.name==='COLOR GLOW');return{lo:F.g('LOW XOVER'),hi:F.g('HIGH XOVER'),md:F.g('MID DRIVE'),sent:[...new Set(__posts.filter(m=>m.t==='set').map(m=>m.l))]}});
  ok(Math.abs(r.lo-500)<15&&Math.abs(r.hi-4000)<1,'COLOR GLOW touch: the low band line lands under the finger at 500 Hz '+JSON.stringify(r));
  ok(r.md>5.5&&r.sent.includes('MID DRIVE')&&r.sent.includes('LOW XOVER'),'COLOR GLOW touch: dragging up in the middle band raises MID DRIVE '+JSON.stringify(r));
  ok(!errs.length,'COLOR GLOW touch: no script errors '+errs[0]);await ctx.close()}
 // MANGLE: hold a room and drag it along the chain; letting go sets ORDER to the order shown. A quick drag does nothing.
 {const ctx=await b.newContext({viewport:{width:1250,height:750},hasTouch:true,isMobile:true}),p=await ctx.newPage(),errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent(html.replace('canvas{position:absolute}','canvas{position:absolute;touch-action:none}'));await p.waitForFunction(()=>__posts.some(m=>m.t==='ready'));
  const N=['DRIVE','FILTER','SQUASH','THUMP'],perms=[];(function P(a,r){if(!r.length){perms.push(a);return}r.forEach((x,i)=>P([...a,x],r.filter((_,j)=>j!==i)))})([],[0,1,2,3]);
  const names=Array.from({length:24},(_,k)=>perms[k===0?0:k===1?6:k<=6?k-1:k].map(i=>N[i]).join(' › '));
  await p.evaluate(names=>{__dbf.open('MANGLE');__dbf.bind({ORDER:{lo:0,hi:23,d:0,v:0,sc:1,lg:false,o:names}});__posts.length=0},names);
  const tick=async n=>{for(let i=0;i<n;i++){await p.evaluate(()=>__dbf.idle(256));await p.waitForTimeout(16)}};await tick(3);
  const it=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name==='MANGLE'),i=F.items.find(i=>i.t==='s'&&i.title==='Drive, filter, squash, thump');return{x:r.left+(i.x+6)*k,y:r.top+(i.y+(i.ty||6))*k,w:(i.w-12)*k,h:i.h*k}});
  const cdp=await ctx.newCDPSession(p),T=(type,x,y)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'?[]:[{x,y}]}),cw=it.w/4,y=it.y+it.h*.4;
  const sets=()=>p.evaluate(()=>__posts.filter(m=>m.t==='set'&&m.l==='ORDER').map(m=>m.v));
  await T('touchStart',it.x+cw*.5,y);for(let i=1;i<=10;i++){await T('touchMove',it.x+cw*.5+i*cw*.21,y);await tick(1)}await T('touchEnd');await tick(3);
  const quick=await sets();
  await T('touchStart',it.x+cw*.5,y);await tick(22);for(let i=1;i<=20;i++){await T('touchMove',it.x+cw*.5+i*cw*2.1/20,y);await tick(1)}await T('touchEnd');await tick(3);
  const held=await sets();
  ok(!quick.length,'MANGLE: a quick drag on the rooms leaves ORDER alone '+JSON.stringify(quick));
  ok(held.length===1&&names[held[0]]==='FILTER › SQUASH › DRIVE › THUMP','MANGLE: holding Drive and dragging it two rooms on sets ORDER to '+(names[held[0]]||JSON.stringify(held)));
  ok(!errs.length,'MANGLE reorder: no script errors '+errs[0]);await ctx.close()}
 // FORMANT: the XY pad. A press puts SHIFT and TILT under the finger, a drag follows it, a double-tap centres both.
 if(active('FORMANT')) {const ctx=await b.newContext({viewport:{width:1250,height:750},hasTouch:true,isMobile:true}),p=await ctx.newPage(),errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent(html.replace('canvas{position:absolute}','canvas{position:absolute;touch-action:none}'));await p.waitForFunction(()=>__posts.some(m=>m.t==='ready'));
  await p.evaluate(()=>{__dbf.open('FORMANT');__dbf.bind({SHIFT:{lo:-12,hi:12,d:0,v:0,sc:1,lg:false},TILT:{lo:-100,hi:100,d:0,v:0,sc:1,lg:false}});__posts.length=0});
  const tick=async n=>{for(let i=0;i<n;i++){await p.evaluate(()=>__dbf.idle(256));await p.waitForTimeout(16)}};await tick(3);
  const it=await p.evaluate(()=>{const r=document.getElementById('fc').getBoundingClientRect(),k=r.width/SW,F=FACES.find(f=>f.name==='FORMANT'),i=F.items.find(i=>i.t==='s'&&i.title==='Shift and tilt'),m=24;
   return{x:r.left+(i.x+6+m)*k,y:r.top+(i.y+i.ty+m)*k,w:(i.w-12-2*m)*k,h:(i.h-i.ty-6-2*m)*k}});
  const cdp=await ctx.newCDPSession(p),T=(type,x,y)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'?[]:[{x,y}]});
  const vals=()=>p.evaluate(()=>{const F=FACES.find(f=>f.name==='FORMANT');return{shift:F.g('SHIFT'),tilt:F.g('TILT'),sent:[...new Set(__posts.filter(m=>m.t==='set').map(m=>m.l))]}});
  await T('touchStart',it.x+it.w*.75,it.y+it.h*.25);await T('touchEnd');await tick(3);const press=await vals();
  await p.waitForTimeout(400);
  await T('touchStart',it.x+it.w*.75,it.y+it.h*.25);for(let i=1;i<=10;i++){await T('touchMove',it.x+it.w*(.75-.06*i),it.y+it.h*(.25+.06*i));await tick(1)}await T('touchEnd');await tick(3);const drag=await vals();
  await p.waitForTimeout(400);
  await T('touchStart',it.x+it.w*.3,it.y+it.h*.6);await T('touchEnd');await p.waitForTimeout(90);await T('touchStart',it.x+it.w*.3,it.y+it.h*.6);await T('touchEnd');await tick(3);const twice=await vals();
  ok(Math.abs(press.shift-6)<.3&&Math.abs(press.tilt-50)<2&&press.sent.includes('SHIFT')&&press.sent.includes('TILT'),'FORMANT: a press puts SHIFT +6 st and TILT 50 % under the finger '+JSON.stringify(press));
  ok(Math.abs(drag.shift+8.4)<.4&&Math.abs(drag.tilt+70)<3,'FORMANT: a drag follows the finger to SHIFT −8.4 st, TILT −70 % '+JSON.stringify(drag));
  ok(Math.abs(twice.shift)<1e-6&&Math.abs(twice.tilt)<1e-6,'FORMANT: a double-tap centres the pad '+JSON.stringify(twice));
  ok(!errs.length,'FORMANT pad: no script errors '+errs[0]);await ctx.close()}
 // PRISM EQ: with the processor's picture fresh, a feed alone repaints nothing (it would draw the same
 // pixels); with it stale, or EQ Match on, the feed repaints. The floating card's cached shadow draws
 // what a canvas shadow draws (rounding only).
 {const{p,errs}=await page();const r=await p.evaluate(async shippedOnly=>{let fresh=0,onLive=0,stale=0,match=0;
   if(!shippedOnly){__dbf.open('PRISM EQ');const F=FACES.find(f=>f.name==='PRISM EQ');
   const P=CanvasRenderingContext2D.prototype,d0=P.drawImage;let draws=0;P.drawImage=function(...a){if(this.canvas.id==='fc')draws++;return d0.apply(this,a)};
   const fr=()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));const a=new Float32Array(1066);for(let i=0;i<533;i++)a[2*i]=a[2*i+1]=.3*Math.sin(i*.05);
   const u=new Uint8Array(a.buffer);let s='';for(const x of u)s+=String.fromCharCode(x);const e=btoa(s);
   const live=()=>__dbf.prismLive({pre:Array(300).fill(-40),post:Array(300).fill(-38),dm:{},lv:{},sm:Array(300).fill(0),ag:0});
   live();await fr();await fr();draws=0;for(let i=0;i<5;i++){__dbf.feed(e);await fr()}fresh=draws;
   draws=0;live();await fr();onLive=draws;
   await new Promise(r=>setTimeout(r,650));draws=0;for(let i=0;i<3;i++){__dbf.feed(e);await fr()}stale=draws;
   live();F.E.match=1;await fr();draws=0;for(let i=0;i<3;i++){__dbf.feed(e);await fr()}match=draws;F.E.match=0;}
   // Generic web HUD shadow cache remains a mandatory production test.
   const c1=document.createElement('canvas'),c2=document.createElement('canvas');c1.width=c2.width=700;c1.height=c2.height=420;
   const g1=c1.getContext('2d'),g2=c2.getContext('2d');let worst=0;
   for(const [k,x,y] of [[2,30.25,40.5],[1.5,61.3,22.7],[2,30.25,40.5]]){for(const g of [g1,g2]){g.setTransform(1,0,0,1,0,0);g.clearRect(0,0,700,420);g.fillStyle='#345';g.fillRect(0,0,700,420);g.setTransform(k,0,0,k,0,0)}
    g1.save();g1.shadowColor='rgba(0,0,0,.55)';g1.shadowBlur=22;g1.shadowOffsetY=8;rr(g1,x,y,180,90,14,'rgba(26,30,36,.92)');g1.restore();shadowCard(g2,x,y,180,90,14,'rgba(26,30,36,.92)');
    const A=g1.getImageData(0,0,700,420).data,B=g2.getImageData(0,0,700,420).data;for(let i=0;i<A.length;i++)worst=Math.max(worst,Math.abs(A[i]-B[i]))}
   return{fresh,onLive,stale,match,worst}},shippedOnly);
  if(!shippedOnly){ok(r.fresh===0&&r.onLive>0,'PRISM EQ: feeds alone repaint nothing while the processor picture is fresh '+JSON.stringify(r));
  ok(r.stale>0&&r.match>0,'PRISM EQ: feeds repaint once its picture is stale or EQ Match is on '+JSON.stringify(r));}
  ok(r.worst<=2,'floating card: cached shadow matches a canvas shadow (worst channel step '+r.worst+')');
  ok(!errs.length,'PRISM EQ quiet feeds: no script errors '+errs[0]);await p.close()}
 await b.close();console.log('pluginfaces host: '+(bad?bad+' failed':'passed'));process.exit(bad?1:0)})();

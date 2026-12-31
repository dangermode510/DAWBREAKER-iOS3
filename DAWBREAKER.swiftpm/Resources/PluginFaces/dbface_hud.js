'use strict';
/* DAWBREAKER: HUD faces. Loads after dbface_rebuilt.js and before dbface_host.js.
   A face drawn this way is its screens across the whole plate, under one slim bar that names its
   pages and sections (no plug-in name: the window bar has it), and one floating HUD for the section
   picked. The HUD docks along the bottom of the biggest screen, under the point it was opened
   from, so it never covers what it edits from above. It shows a section's menus in its header,
   up to HUD_MAX values as flat rings, sliders or draggable numbers (HUDK), and every switch as a
   pill along its foot. Values past HUD_MAX, and menus past the first two, wait behind More, which
   widens the same HUD to the right. The HUD slides up into place and back down, and More slides
   open and shut. ✕ puts the HUD away; a section in the bar brings it back.
   The faces' own screens, touch and parameters are unchanged: only the chrome and the controls
   are drawn here. */
/* ring (r), slider (s) or draggable number (n) per control; any control not named is a ring.
   Written from the checklist by tools/pluginfaces/hud_kinds.py. */
const HUDK={"CONTROL":{"CC":"s","RATE":"s","DEPTH":"s","CENTER":"s"},"GROOVE":{"TIMING":"s","VELOCITY":"s","CHANCE":"s","PITCH ±":"s"},"KEYMAP":{"SEMITONES":"s","OCTAVE":"s"},"VELOCITY":{"SCALE":"s","OFFSET":"s","CURVE":"s","MIN":"s","MAX":"s"},"REMAP":{"IN CC":"s","OUT CC":"s","ADD":"s","SCALE":"s"},"PRISM EQ":{"THRESH":"s","DYN RANGE":"n","DENSITY":"s","ATTACK":"n","RELEASE":"n","SCALE":"s","PAN":"s","AMOUNT":"s"},"MIRROR EQ":{"APPLY":"s","SMOOTHING":"s","MAX GAIN":"s","LOW LIMIT":"s","HIGH LIMIT":"s","OUTPUT":"s"},"ADAPTIVE LIMITER":{"WIDTH":"s","CEILING":"s"},"COMPRESSOR":{"INPUT":"s","OUTPUT":"s","MIX":"s"},"DE-ESSER":{"THRESHOLD":"s","RANGE":"s"},"ENVELOPER":{"OUTPUT":"s"},"EXPANDER":{"THRESH":"s","RANGE":"s"},"LIMITER":{"CEILING":"s","GAIN":"s"},"MULTIPRESSOR":{"LOW X":"s","HIGH X":"s","RATIO":"s","RELEASE":"s","LOW":"s","MID":"s","HIGH":"s","OUTPUT":"s"},"NOISE GATE":{"THRESH":"s","RANGE":"s"},"FINISHER":{"INPUT":"s","OUTPUT":"s","GAIN":"s","CEILING":"s"},"QUADPRESS":{"OUTPUT":"s","MIX":"s"},"SPECTRAL PRESS":{"THRESHOLD":"s","RANGE":"s","MIX":"s","OUTPUT":"s"},"RED CLIP":{"INPUT":"s","CEILING":"s","MIX":"s","OUTPUT":"s","DRY":"s","WET":"s"},"COLOR GLOW":{"OUTPUT":"s"},"CLIP DISTORTION":{"OUTPUT":"s"},"OVERDRIVE":{"LEVEL":"s","DRY / WET":"s"},"PHASE DISTORTION":{"MIX":"s","OUTPUT":"s"},"DUST":{"MIX":"s","FEEDBACK":"s","OUTPUT":"s"},"MULTI-TAP DESIGNER":{"FEEDBACK":"s","MIX":"s"},"SAMPLE DELAY":{"LEFT":"s","RIGHT":"s","OUTPUT":"s"},"STEREO DELAY":{"FEEDBACK":"s","WIDTH":"s","OUTPUT":"s"},"TAPGRID":{"FEEDBACK":"s","LEVEL":"s","PAN":"s","MIX":"s"},"MOTION PAD":{"X":"s","Y":"s","ECHO LEVEL":"s","RELEASE":"s","MIX":"s","OUTPUT":"s"},"DOWNSHIFT":{"MIX":"s"},"PITCHLINE":{"AMOUNT":"s","MIX":"s"},"SHAPESHIFT":{"MIX":"s","WIDTH":"s","INPUT":"s","OUTPUT":"s"},"SWINGSHIFT":{"SWING":"s","GRAIN":"s","MIX":"s"},"SHRAPNEL":{"THRESHOLD":"s","MIX":"s"},"WIRETAP":{"MIX":"s","OUTPUT":"s"},"BLAST RADIUS":{"WIDTH 1":"s","WIDTH 2":"s","WIDTH 3":"s","WIDTH 4":"s","CROSSOVER 1":"s","CROSSOVER 2":"s","CROSSOVER 3":"s","OUTPUT":"s","GAIN 1":"s","GAIN 2":"s","GAIN 3":"s","GAIN 4":"s"},"DIRECTION MIXER":{"WIDTH":"s","BALANCE":"s","BASS FREQ":"s","DELAY":"s","OUTPUT":"s"},"STEREO SPREAD":{"WIDTH":"s","BALANCE":"s","BASS FREQ":"s","DELAY":"s","OUTPUT":"s"},"BPM COUNTER":{"SENSITIVITY":"s","MIN BPM":"s","MAX BPM":"s"},"CORRELATION METER":{"AVERAGE":"s"},"GAIN":{"GAIN":"s","PAN":"s","OUTPUT":"s"},"HUSH":{"OUTPUT":"s"},"I/O":{"SEND LEVEL":"s","RETURN LEVEL":"s","LATENCY":"s","MIX":"s"},"OFFSET":{"LEFT":"s","RIGHT":"s","OUTPUT":"s"},"OUTPOST":{"SEND LEVEL":"s","RETURN LEVEL":"s","LATENCY":"s","MIX":"s"},"TEST OSCILLATOR":{"LEVEL":"s"}};
/* faces that keep their own chrome: CONSOLE E (hardware plate) and PRISM EQ (its own band HUD) */
const HUD_SKIP=new Set(['CONSOLE E','PRISM EQ']);
/* the section a face opens on and lists first, where its first panel isn't the one most reached for:
   PITCHLINE corrects to its key, so Key comes before the rest */
const HUD_FIRST={'PITCHLINE':'Key'};
const HUD_MAX=4,HUD_BAR=24,HUD_HEAD=36,HUD_CTL=88,HUD_FOOT=40,HUD_PAD=10,HUD_GAP=8,HUD_CHIP=26,HUD_MOREW=80,HUD_XW=30,HUD_TOUCH=44;
/* sentence case, keeping single letters (PHASE L), numbered names (T3) and short forms (HPF, LFO) upper case */
const HUD_UP=new Set(['CC','HPF','LPF','LF','LMF','HMF','HF','EQ','LFO','BPM','MS','FX','FB','ADSR','XY','LUFS','DC','MIDI','ST','LR','IR']);
const hudCap=s=>s.split(' ').map((w,i)=>{const u=w.toUpperCase();if(w.length===1||HUD_UP.has(u.replace(/[^A-Z]/g,''))||/^[A-Z]+\d+$/.test(w))return w;if(u==='DB')return'dB';const l=w.toLowerCase();return i?l:l.charAt(0).toUpperCase()+l.slice(1)}).join(' ');
const hudKind=(F,l)=>(HUDK[F.name]||{})[l]||'r';
const hudW=k=>k==='s'?156:k==='n'?84:88;
/* the layout without its panels: screens keep their shares */
function hudStrip(it){if(!it)return null;if(it.t==='p')return null;if(it.t==='r'||it.t==='c'){const k=it.k.map(([s,c])=>[s,hudStrip(c)]).filter(x=>x[1]);if(!k.length)return null;if(k.length===1)return k[0][1];return{...it,k}}return it}
/* the panels in order, as sections: untitled neighbours join the one before; labels keep their
   short names unless two would read the same */
function hudSections(F,L){const out=[];const walk=it=>{if(!it)return;if(it.t==='r'||it.t==='c'){it.k.forEach(k=>walk(k[1]));return}if(it.t!=='p'||!it.labs)return;
  const items=it.labs.map(s=>{const[a,b]=LB(s);return{j:F.ix[a],l:a,lab:b||a}}).filter(q=>q.j!=null);if(!items.length)return;
  if(!it.title){const m=out.find(x=>!x.own);if(m)m.items.push(...items);else out.unshift({t:'',own:false,items})}else out.push({t:it.title,own:true,items,strip:it.hud})};walk(L);
 const nm=hudCap(F.name);
 /* a small plug-in is one HUD, named after it, as the designs draw it */
 if(!F.pages&&out.length>1&&out.reduce((s,x)=>s+x.items.filter(q=>F.P[q.j].k==='k').length,0)<=6){const all=out.flatMap(x=>x.items);out.length=0;out.push({t:nm,own:true,items:all})}
 /* on a page, a tab named after the page would repeat the page's own tab: its loose controls join the first titled section */
 if(F.pages&&out.length>1&&!out[0].own){const loose=out.shift();out[0].items.push(...loose.items)}
 const lead=HUD_FIRST[F.name],li=lead?out.findIndex(x=>x.t===lead):-1;if(li>0)out.unshift(...out.splice(li,1));
 const first=F.pages?hudCap(F.pages[F.pg||0].t):nm;out.forEach(s=>{if(!s.t)s.t=first;const seen={};s.items.forEach(q=>seen[q.lab]=(seen[q.lab]||0)+1);s.items.forEach(q=>{if(seen[q.lab]>1)q.lab=q.l})});return out}
/* what the HUD shows and what waits behind More: at most HUD_MAX controls, 2 menus and 4 switches, fewer when
   the HUD would be wider than its screen (head = the header's width without its menus) */
const HUD_PILL=110;
const hudSplit=(F,sec,avail,head)=>{const k=[],t=[],m=[];for(const q of sec.items){const p=F.P[q.j];(p.k==='t'?t:p.k==='s'?m:k).push(q)}
 let nk=Math.min(HUD_MAX,k.length),nt=Math.min(4,t.length),nm=Math.min(2,m.length);
 while(nk>1&&k.slice(0,nk).reduce((s,q)=>s+hudW(hudKind(F,q.l)),0)+HUD_PAD*2>avail)nk--;
 while(nt>1&&nt*HUD_PILL+HUD_PAD*2>avail)nt--;
 const extra=nk<k.length||nt<t.length||nm<m.length;
 while(nm>0&&head+m.slice(0,nm).reduce((s,q)=>s+hudChipW(F,q)+6,0)+(extra||nm<m.length?HUD_MOREW+8:0)>avail)nm--;
 return{show:k.slice(0,nk),menus:m.slice(0,nm),toggles:t.slice(0,nt),more:[...k.slice(nk),...m.slice(nm),...t.slice(nt)]}};
/* ---- drawing ---- */
const hudBi=p=>p.lo<0&&p.hi>0&&!p.lg,hudZero=p=>(0-p.lo)/((p.hi-p.lo)||1);
function hudRing(g,F,q,x,y,w){const p=F.P[q.j],n=F.n[q.j],cx=x+w/2,r=25,cy=y+22+r+4,a0=Math.PI*.75,sw=Math.PI*1.5;
 T(g,hudCap(q.lab),cx,y+12,12,DIM,'center',500);
 g.lineCap='round';g.lineWidth=4;g.beginPath();g.arc(cx,cy,r,a0,a0+sw);g.strokeStyle='rgba(255,255,255,.13)';g.stroke();
 const c=hudBi(p)?hudZero(p):0,lo=Math.min(c,n),hi=Math.max(c,n);if(hi-lo>.002){g.beginPath();g.arc(cx,cy,r,a0+sw*lo,a0+sw*hi);g.strokeStyle=F.a;g.stroke()}g.lineCap='butt';
 const a=a0+sw*n;ci(g,cx+Math.cos(a)*r,cy+Math.sin(a)*r,4.2,'#fff');
 const[v,u]=hudVal(p,n);T(g,v,cx,cy-(u?3:0),v.length>5?12.5:14.5,INK,'center',700);if(u)T(g,u,cx,cy+12,10,DIM,'center',500)}
function hudSlider(g,F,q,x,y,w){const p=F.P[q.j],n=F.n[q.j],x0=x+10,x1=x+w-10,ty=y+66;
 T(g,hudCap(q.lab),x0,y+14,12,DIM,'left',500);const[v,u]=hudVal(p,n);T(g,v+(u?' '+u:''),x0,y+38,15.5,INK,'left',700);
 rr(g,x0,ty-1.5,x1-x0,3,1.5,'rgba(255,255,255,.16)');const c=hudBi(p)?hudZero(p):0,a=x0+(x1-x0)*Math.min(c,n),b=x0+(x1-x0)*Math.max(c,n);rr(g,a,ty-1.5,Math.max(0,b-a),3,1.5,F.a);
 const tx=x0+(x1-x0)*n;rr(g,tx-2,ty-9,4,18,2,'#fff')}
function hudNumber(g,F,q,x,y,w){const p=F.P[q.j],n=F.n[q.j],cx=x+w/2;T(g,hudCap(q.lab),cx,y+24,12,DIM,'center',500);const[v,u]=hudVal(p,n);T(g,v+(u?' '+u:''),cx,y+50,17,INK,'center',700);pl(g,2,(_,i)=>[cx-4+i*4,y+68+(i===1?3:0)],'rgba(255,255,255,.22)',1.4)}
/* value and unit apart, as the designs write them: "375" over "ms" */
function hudVal(p,n){const s=String(show(p,n)),m=s.match(/^(.*?[\d.]+)\s*([^\d\s].*)?$/);return m?[m[1],m[2]||'']:[s,'']}
function hudPill(g,F,q,x,y,w,h){const on=F.n[q.j]>.5;rr(g,x,y,w,h,9,on?A(F.a,.24):'rgba(255,255,255,.07)');const sx=x+12,sy=y+h/2;rr(g,sx,sy-7.5,26,15,7.5,on?F.a:'rgba(255,255,255,.22)');ci(g,on?sx+18.5:sx+7.5,sy,5.5,'#fff');g.font=`600 12.5px ${SF}`;const t=hudCap(q.lab),z=Math.min(12.5,12.5*(w-54)/Math.max(1,g.measureText(t).width));T(g,t,sx+34,sy+.5,z,INK,'left',600)}
function hudChip(g,F,q,x,y,w,h=18){const p=F.P[q.j],c=Math.round(F.n[q.j]*(p.o.length-1)),z0=h>20?12.5:11.5;rr(g,x,y,w,h,h>20?7:5,'rgba(255,255,255,.07)');g.font=`600 ${z0}px ${SF}`;const t=String(p.o[c]),z=Math.min(z0,z0*(w-28)/Math.max(1,g.measureText(t).width));T(g,t,x+10,y+h/2+.5,z,INK,'left',600);pl(g,2,(_,i)=>[x+w-16+i*3.5,y+h/2+1+(i===1?3:0)],DIM,1.4)}
let hudM=null;const hudChipW=(F,q)=>{const p=F.P[q.j];const g=hudM||(hudM=document.createElement('canvas').getContext('2d'));if(!g)return 96;g.font=`600 12.5px ${SF}`;return Math.min(160,Math.max(64,Math.max(...p.o.map(o=>g.measureText(String(o)).width))+38))};
/* A floating card's soft shadow and fill. The blur is the costliest thing a face draws each frame, and
   the card rarely changes size or place, so the shadowed card is drawn once into a bitmap at the
   canvas's own pixels (same sub-pixel offset, same blur in device pixels, as canvas shadows ignore the
   transform) and copied in after; a new size, place, scale or fill draws it again. */
const cardShadows=new Map();
function shadowCard(g,x,y,w,h,r,fill){const m=g.getTransform();
 if(m.b||m.c||!(m.a>0)||!(m.d>0)){g.save();g.shadowColor='rgba(0,0,0,.55)';g.shadowBlur=22;g.shadowOffsetY=8;rr(g,x,y,w,h,r,fill);g.restore();return}
 const X=m.a*x+m.e,Y=m.d*y+m.f,ix=Math.floor(X),iy=Math.floor(Y),pad=48,al=g.globalAlpha,
  key=[m.a,m.d,X-ix,Y-iy,w,h,r,fill,al].join('|');let c=cardShadows.get(key);
 if(!c){c=document.createElement('canvas');c.width=Math.ceil(m.a*w)+2*pad+2;c.height=Math.ceil(m.d*h)+2*pad+2;const o=c.getContext('2d');
  o.setTransform(m.a,0,0,m.d,pad+X-ix,pad+Y-iy);o.globalAlpha=al;o.shadowColor='rgba(0,0,0,.55)';o.shadowBlur=22;o.shadowOffsetY=8;rr(o,0,0,w,h,r,fill);
  if(cardShadows.size>=6)cardShadows.delete(cardShadows.keys().next().value);cardShadows.set(key,c)}
 g.save();g.setTransform(1,0,0,1,0,0);g.globalAlpha=1;g.drawImage(c,ix-pad,iy-pad);g.restore()}
/* Option 1, shared neutral pigment and cover with Model/NativeFace.swift HUDSmoke.
   The face is already composited before this call. Frost just the card's local backing:
   two canvas blits through one tiny, reused surface (never full-canvas snapshots, reads,
   per-frame allocations, a new clock or a CSS filter over the controls). */
const HUD_SMOKE={ink:31,cover:.90,edge:.22,lowW:64,lowH:32};
const hudClearFrost=()=>!!window.__dbfClearFrost&&!hudSolid();
const hudInkPlate=(g,x,y,w,h)=>{if(hudClearFrost())rr(g,x,y,w,h,5,"rgba(31,31,31,.88)")};
const hudSolid=()=>!!(window.matchMedia&&(matchMedia('(prefers-reduced-transparency: reduce)').matches||matchMedia('(prefers-contrast: more)').matches));
let hudFrost=null;
function frostHUD(g,x,y,w,h){
  const m=g.getTransform(), c=g.canvas;
  if(m.b||m.c||m.a<=0||m.d<=0||![x,y,w,h,m.a,m.d,m.e,m.f].every(Number.isFinite)||w<=1||h<=1)return;
  const sx=m.a*x+m.e,sy=m.d*y+m.f,ex=sx+m.a*w,ey=sy+m.d*h;
  const a=Math.max(0,sx),b=Math.max(0,sy),e=Math.min(c.width,ex),f=Math.min(c.height,ey);
  if(e-a<=1||f-b<=1)return;
  if(!hudFrost){const small=document.createElement('canvas');small.width=HUD_SMOKE.lowW;small.height=HUD_SMOKE.lowH;hudFrost=small.getContext('2d')}
  if(!hudFrost)return;
  const q=hudFrost,sw=HUD_SMOKE.lowW,sh=HUD_SMOKE.lowH;
  q.clearRect(0,0,sw,sh);q.imageSmoothingEnabled=true;
  q.drawImage(c,a,b,e-a,f-b,0,0,sw,sh);
  g.save();g.beginPath();g.roundRect(x,y,w,h,14);g.clip();g.imageSmoothingEnabled=true;
  g.drawImage(q.canvas,(a-m.e)/m.a,(b-m.f)/m.d,(e-a)/m.a,(f-b)/m.d);
  g.restore()
}
function hudGlass(g,x,y,w,h,F){
  const solid=hudSolid(),t=HUD_SMOKE.ink;
  if(!solid)frostHUD(g,x,y,w,h);
  rr(g,x,y,w,h,14,`rgba(${t},${t},${t},${solid?1:hudClearFrost()?.25:HUD_SMOKE.cover})`);
  g.beginPath();g.roundRect(x+.5,y+.5,w-1,h-1,14);g.strokeStyle=`rgba(255,255,255,${HUD_SMOKE.edge})`;g.lineWidth=1;g.stroke()
}
/* ---- a control's touch: rings and numbers drag up and down (the host's own knob drag, double tap
   resets); a slider follows the finger along its track; a switch flips; a menu opens its list ---- */
function hudHit(F,q,k,x,y,w,h,more){if(k==='s'){const x0=x+10,x1=x+w-10,set=lx=>{F.n[q.j]=cl((x+lx-x0)/(x1-x0));F.stale=true};F.hudHits.push({x,y,w,h,sj:q.j,more,ptr:{down:(_,lx)=>set(lx),move:(_,lx)=>set(lx),up(){}}});return}
 F.hudHits.push({x,y,w,h,j:q.j,more})}
/* ---- the chrome ---- */
function schromeHud(F,c,k){F.hudFace=1;const g=c.getContext('2d');g.setTransform(k*W/SW,0,0,k*W/SW,0,0);g.clearRect(0,0,SW,SH);F.hits=[];F.items=[];F.hudHits=[];const st=F.hs||(F.hs={});
 bx(g,0,0,SW,SH,'#0d1015');rr(g,6,6,SW-12,SH-12,16,'rgba(22,25,30,.96)');g.beginPath();g.roundRect(6.5,6.5,SW-13,SH-13,16);g.strokeStyle='rgba(255,255,255,.12)';g.lineWidth=1;g.stroke();
 const L=F.pages?F.pages[F.pg||0].l(F):F.lay(F),secs=hudSections(F,L);
 if(st.hudSec==null)st.hudSec=0;if(st.hudSec>=secs.length)st.hudSec=secs.length?0:-1;
 /* the slim bar: pages, then the sections of this page */
 let bx0=20;const tab=(t,on,fn,z,pw)=>{g.font=`${on?700:600} ${z}px ${SF}`;const w=Math.max(56,g.measureText(t).width+20);if(on)rr(g,bx0+6,6+HUD_BAR-5,w-12,2,1,F.a);T(g,t,bx0+w/2,6+HUD_BAR/2,z,on?INK:DIM,'center',on?700:600);
  if(pw!=null){const pj=F.ix[pw],lit=pj==null||F.n[pj]>.5;ci(g,bx0-2,6+HUD_BAR/2,4,lit?F.a:'rgba(255,255,255,.2)');if(pj!=null)F.hits.push({x:bx0-12,y:6,w:18,h:HUD_BAR,fn:()=>F.n[pj]=+!(F.n[pj]>.5)})}
  F.hits.push({x:bx0,y:0,w,h:6+HUD_BAR+HUD_GAP,ns:1,fn,tab:t,on});bx0+=w+2};
 if(F.pages){F.pages.forEach((p,i)=>{if(p.pw!=null)bx0+=12;tab(hudCap(p.t),(F.pg||0)===i,()=>{if((F.pg||0)===i){st.hudSec=st.hudSec<0?0:-1}else{F.pg=i;st.hudSec=0}st.hudMore=0;st.hudX=null},12,p.pw)});sg(g,bx0+6,11,bx0+6,6+HUD_BAR-5,'rgba(255,255,255,.14)',1);bx0+=14}
 if(!(F.pages&&secs.length<2))secs.forEach((s,i)=>tab(s.t,st.hudSec===i,()=>{st.hudSec=st.hudSec===i&&st.hudX==null?-1:i;st.hudMore=0;st.hudX=null},11.5));
 if(F.right&&F.name==='FINISHER'){g.font=`600 12px ${SF}`;const t=F.right[0],w=g.measureText(t).width+22,x=SW-20-w;rr(g,x,9,w,18,5,'rgba(255,255,255,.08)');T(g,t,x+w/2,18.5,11.5,INK,'center',600);F.hits.push({x,y:6,w,h:HUD_BAR,ns:1,importKey:1,fn:()=>window.__dbfPost({t:'act',a:'IMPORT AUDIO'})})}
 sg(g,14,6+HUD_BAR,SW-14,6+HUD_BAR,'rgba(255,255,255,.08)',1);
 /* the screens, across the rest of the plate */
 const top=6+HUD_BAR+8,S0=hudStrip(L);place(F,S0,16,top,SW-32,SH-16-top);
 for(const it of F.items){if(it.t!=='s')continue;well(g,it.x,it.y,it.w,it.h,10);it.ty=0;if(it.title||it.tabs){it.ty=18;if(!it.tabs)T(g,it.title||'',it.x+11,it.y+10,10.5,DIM,'left',600);if(it.tabs){const id=it.id||it.title;let tx2=it.x+it.w-6;const cur=F.tab[id]||0;for(let i=it.tabs.length-1;i>=0;i--){g.font=`600 10px ${SF}`;const tw=g.measureText(it.tabs[i]).width+14;tx2-=tw+3;key(g,tx2,it.y+2,tw,15,it.tabs[i],i===cur,F.a,10);F.hits.push({x:tx2-2,y:it.y-2,w:tw+4,h:24,ns:1,fn:()=>F.tab[id]=i})}it.ty=19;g.font=`600 10.5px ${SF}`;if(it.title&&it.x+11+g.measureText(it.title).width<tx2-6)T(g,it.title,it.x+11,it.y+10,10.5,DIM,'left',600)}}
  if(it.ptr)F.hits.push({x:it.x,y:it.y,w:it.w,h:it.h,ns:1,ptr:it.ptr});if(it.drag)F.hits.push({x:it.x,y:it.y+it.ty,w:it.w,h:it.h-it.ty,sd:it.drag})}
 /* the bar's tabs take a finger: their touch reaches down through the gap and the screens' title row (not where a
    screen has its own tab keys) */
 {const touch=hudTouch(),reach=Math.min(Math.max(6+HUD_BAR+HUD_GAP,touch),top+18);
  for(const h of F.hits.filter(h=>h.tab)){const keys=F.hits.some(z=>!z.tab&&z.fn&&z.y>=top-1&&z.y<reach&&z.x<h.x+h.w&&z.x+z.w>h.x);
   F.hudHits.push({...h,h:keys?top:reach,barTab:1})}}
 /* the HUD: it slides up into place and back down when put away (hudTween) */
 const sec=secs[st.hudSec];hudTween(st,'aOpen',sec?1:0);
 const big=F.items.filter(i=>i.t==='s').reduce((a,b)=>!a||b.w*b.h>a.w*a.h?b:a,null);
 if(!sec||!big){if(st.hudDraw&&hudTV(st.aOpen)>.001){const d=st.hudDraw;F.items.push({t:'h',x:0,y:0,w:SW,h:SH,ty:.001,live:g=>{g.translate(-6,-.001);d(g)}})}else st.hudDraw=null;return}
 g.font=`700 12.5px ${SF}`;const nameW=g.measureText(sec.t).width,avail=big.w-20,left=big.x+10,right=big.x+big.w-10,bottom=big.y+big.h-10;
 const sp=hudSplit(F,sec,avail,34+nameW+12+HUD_XW+8);
 /* Insta-Master's hand reached a control behind More: More opens (once per control, so a tap can close it) */
 if(F.hand>=0&&F.handSeen!==F.hand){F.handSeen=F.hand;st.hudMore=+sp.more.some(q=>q.j===F.hand)}
 const kinds=sp.show.map(q=>hudKind(F,q.l)),cw=kinds.map(hudW);
 /* a section's own row (PITCHLINE's keyboard of notes in use) sits after its values in the same lane */
 const strip=sec.strip||null,stripW=strip?strip.w:0;
 const menusW=sp.menus.reduce((s,q)=>s+hudChipW(F,q)+6,0);
/* the header keeps its keys big enough for a finger: More and ✕ take at least HUD_TOUCH points across and down */
 const headW=34+nameW+12+menusW+(sp.more.length?HUD_MOREW+8:0)+HUD_XW+8,bodyW=cw.reduce((s,w)=>s+w,0)+stripW+HUD_PAD*2,footW=Math.min(avail,sp.toggles.length*128+HUD_PAD*2);
 const w=Math.min(Math.max(avail,headW,bodyW),Math.max(Math.min(260,avail),headW,bodyW,footW));
 /* lanes: the row of values under the header, and the row of switches along the foot. A HUD whose extras need a foot
    gets one from the start, so More never makes it taller */
 const ctl=sp.show.length>0||!!strip,maxMore=SW-44-w;let foot=sp.toggles.length>0||(!ctl&&sp.more.length>0);
 /* extras too wide for the plate: sliders become rings, then values past the row go down to the foot row as
    draggable numbers (a HUD that needs that row has it from the start) */
 let mLay=hudMoreLay(F,sp.more,ctl,foot,0,maxMore);if(mLay.w>maxMore&&!foot){foot=true;mLay=hudMoreLay(F,sp.more,ctl,foot,0,maxMore)}
 const h=HUD_HEAD+(ctl?HUD_CTL:0)+(foot?HUD_FOOT+6:0)+HUD_PAD;mLay=hudMoreLay(F,sp.more,ctl,foot,h,maxMore);
 /* More widens the same HUD to the right at the same height: its controls sit in the HUD's own lanes and come out
    from behind a wall at the HUD's right edge. The HUD keeps its left edge while the screen has room, moves left
    inside its screen next, and only then grows on over the plate */
 const more=!!(st.hudMore&&sp.more.length);hudTween(st,'aMore',more?1:0);
 const xc=Math.max(20,cl((st.hudX!=null?st.hudX:big.x+big.w/2)-w/2,left,right-w));
 const mw=sp.more.length?mLay.w:0;
 const plateR=SW-24;let xo=Math.max(left,Math.min(xc,right-w-mw));if(xo+w+mw>plateR)xo=Math.max(20,plateR-w-mw);
 const X=more?xo:xc,W2=more?w+mw:w,H=h,y=bottom-H;
 const geo={x:X,y,w:W2,h:H,cw:w,ch:h,xc,xo,wo:w+mw,ho:h,bottom,side:true,mx:more?X+w:0,my:more?y:0,mw:more?mw:0,mh:more?h:0};st.hudGeo=geo;
 F.hudHits.push({x:X,y,w:W2,h:H,ns:1,fn(){}});
 /* header: power of the page, name, menus, More, ✕ (More and ✕ ride the HUD's right edge) */
 /* a key's touch grows to a finger's size inside the HUD: across, and down from the HUD's top edge, never above it */
 const touch=hudTouch(),grow=(r,both)=>{const gw=both?Math.max(r.w,touch):r.w,gh=Math.max(r.h,touch);return{...r,x:r.x-(gw-r.w)/2,y,w:gw,h:Math.max(gh,r.y+r.h-y)}};
 let hx=X+HUD_PAD+24+nameW+12;sp.menus.forEach(q=>{const mwq=hudChipW(F,q);F.hudHits.push(grow({x:hx,y:y+(HUD_HEAD-HUD_CHIP)/2,w:mwq,h:HUD_CHIP,j:q.j}));hx+=mwq+6});
 const tw=sp.toggles.length?(w-HUD_PAD*2-(sp.toggles.length-1)*6)/sp.toggles.length:0;sp.toggles.forEach((q,i)=>F.hudHits.push({x:X+HUD_PAD+i*(tw+6),y:y+h-HUD_PAD-HUD_FOOT,w:tw,h:HUD_FOOT,j:q.j}));
 const bx2=X+(w-cw.reduce((s,v)=>s+v,0)-stripW)/2;let cx=bx2;sp.show.forEach((q,i)=>{hudHit(F,q,kinds[i],cx,y+HUD_HEAD,cw[i],HUD_CTL);cx+=cw[i]});
 if(strip)F.hudHits.push(...strip.hits(F,cx,y+HUD_HEAD,stripW,HUD_CTL));
 /* the controls behind More take touches exactly where they are drawn once it is open */
 if(more)mLay.cells.forEach(c=>{const cx2=X+w+c.dx,cy2=y+c.dy;if(F.P[c.q.j].k==='k')hudHit(F,c.q,c.k,cx2,cy2,c.w,c.h,1);else F.hudHits.push({x:cx2,y:cy2,w:c.w,h:c.h,j:c.q.j,more:1})});
 /* More and ✕ last, so their finger-sized areas win over the controls under their edges */
 if(sp.more.length)F.hudHits.push(grow({x:X+W2-HUD_PAD-HUD_XW-4-HUD_MOREW,y:y+(HUD_HEAD-HUD_CHIP)/2,w:HUD_MOREW,h:HUD_CHIP,ns:1,hudMoreKey:1,fn:()=>{st.hudMore=+!st.hudMore}},true));
 F.hudHits.push(grow({x:X+W2-HUD_PAD-HUD_XW,y,w:HUD_XW+HUD_PAD,h:HUD_HEAD,ns:1,hudClose:1,fn:()=>{st.hudSec=-1;st.hudMore=0}},true));
 /* drawn live over the screens */
 const draw=g=>hudPaint(g,F,sec,sp,kinds,cw,geo,mLay,tw);st.hudDraw=draw;
 F.items.push({t:'h',x:0,y:0,w:SW,h:SH,ty:.001,live:g=>{g.translate(-6,-.001);draw(g)}})}
/* the smallest touch area in face units: HUD_TOUCH points at the size the canvas is shown */
const hudTouch=()=>{const v=document.getElementById('fc'),cw=v&&v.getBoundingClientRect().width;return Math.min(72,cw?HUD_TOUCH*SW/cw:HUD_TOUCH)};
/* the More part's cells, from the wall: values and menus in the row of values (a menu as its name over its chip),
   switches in the row along the foot; with no row of values, menus join the foot row as name and chip side by side */
function hudMoreLay(F,qs,ctl,foot,h,maxW=1e9){const lay=(ringOnly,spill)=>{const cells=[];let cx=HUD_PAD,fx=HUD_PAD;const fy=h-HUD_PAD-HUD_FOOT,ctlLane=ctl||!foot;
 const g=hudM||(hudM=document.createElement('canvas').getContext('2d'));
 for(const q of qs){const p=F.P[q.j];
  if(p.k==='k'){let k=hudKind(F,q.l);if(ringOnly&&k==='s')k='r';const w=hudW(k);
   if(spill&&foot&&cx+w+HUD_PAD>maxW){cells.push({q,k:'c',dx:fx,dy:fy,w:118,h:HUD_FOOT});fx+=124}else{cells.push({q,k,dx:cx,dy:HUD_HEAD,w,h:HUD_CTL});cx+=w}}
  else if(p.k==='t'){if(foot){cells.push({q,dx:fx,dy:fy,w:128,h:HUD_FOOT});fx+=134}else{cells.push({q,dx:cx+4,dy:HUD_HEAD+(HUD_CTL-HUD_FOOT)/2,w:128,h:HUD_FOOT});cx+=136}}
  else{const cw=hudChipW(F,q);if(ctlLane){const w=Math.max(104,cw+20);cells.push({q,menu:'v',dx:cx,dy:HUD_HEAD,w,h:HUD_CTL});cx+=w}
   else{let lw=60;if(g){g.font=`500 12px ${SF}`;lw=g.measureText(hudCap(q.lab)).width+10}cells.push({q,menu:'h',lw,dx:fx,dy:fy,w:lw+cw,h:HUD_FOOT});fx+=lw+cw+6}}}
 return{w:Math.max(cx,fx)+HUD_PAD,cells}};
 let r=lay(false,false);if(r.w>maxW)r=lay(true,false);if(r.w>maxW)r=lay(true,true);return r}
/* a value in the foot row: its name and its value side by side, dragged up and down like a ring */
function hudCompact(g,F,q,x,y,w,h){const p=F.P[q.j],n=F.n[q.j];rr(g,x,y,w,h,9,'rgba(255,255,255,.06)');T(g,hudCap(q.lab),x+10,y+h/2+.5,11.5,DIM,'left',500);const[v,u]=hudVal(p,n);T(g,v+(u?' '+u:''),x+w-10,y+h/2+.5,13,INK,'right',700);rr(g,x+10,y+h-5,(w-20)*n,2,1,F.a)}
/* ---- motion: a value eases to its target over HUD_MS (ease-out); none under Reduce Motion ---- */
const HUD_MS=(window.matchMedia&&matchMedia('(prefers-reduced-motion: reduce)').matches)?0:260;
function hudTween(st,k,to){const a=st[k];if(!a){st[k]={from:to,to,t0:0};return}if(a.to!==to){a.from=hudTV(a);a.to=to;a.t0=performance.now()}}
function hudTV(a){if(!a)return 0;const t=HUD_MS?Math.min(1,(performance.now()-a.t0)/HUD_MS):1;return a.from+(a.to-a.from)*(1-Math.pow(1-t,3))}
const hudMoving=a=>a&&HUD_MS&&performance.now()-a.t0<HUD_MS;
/* the control Insta-Master's hand is on: a ring in the plug-in's colour round it */
function hudHand(g,F,j,x,y,w,h){if(F.hand!==j)return;g.save();rr(g,x+2,y+2,w-4,h-4,10,A(F.a,.12));g.beginPath();g.roundRect(x+2.75,y+2.75,w-5.5,h-5.5,9.5);g.strokeStyle=F.a;g.lineWidth=1.5;g.stroke();g.restore()}
function hudPaint(g,F,sec,sp,kinds,cw,geo,mLay,tw){const st=F.hs,q=hudTV(st.aOpen),m=sp.more.length?hudTV(st.aMore):0;
 if(hudMoving(st.aOpen)||hudMoving(st.aMore))window.__dbfRepaint();if(q<=.001)return;
 const{cw:w,ch:h}=geo,mwAll=sp.more.length?mLay.w:0,x=geo.xc+(geo.xo-geo.xc)*m,W2=w+mwAll*m,H=h,y=geo.bottom-H;
 g.save();g.globalAlpha=q;g.translate(0,(1-q)*22);
 hudGlass(g,x,y,W2,H,F);
 hudInkPlate(g,x+5,y+4,W2-10,HUD_HEAD-8);
 /* behind the wall: the extras ride the opening edge out from under the HUD's right side */
 if(m>.001){g.save();g.beginPath();g.rect(x+w,y,W2-w,H);g.clip();
  const mx=x+w-(1-m)*mwAll;g.globalAlpha=q*Math.min(1,m*1.6);
  mLay.cells.forEach(c=>{const cx2=mx+c.dx,cy2=y+c.dy,p=F.P[c.q.j];hudInkPlate(g,cx2+2,cy2+2,c.w-4,c.h-4);hudHand(g,F,c.q.j,cx2,cy2,c.w,c.h);
   if(p.k==='k')c.k==='c'?hudCompact(g,F,c.q,cx2,cy2,c.w,c.h):(c.k==='s'?hudSlider:c.k==='n'?hudNumber:hudRing)(g,F,c.q,cx2,cy2,c.w);
   else if(p.k==='t')hudPill(g,F,c.q,cx2,cy2,c.w,c.h);
   else if(c.menu==='v'){const chw=Math.min(c.w-16,hudChipW(F,c.q));T(g,hudCap(c.q.lab),cx2+c.w/2,cy2+12,12,DIM,'center',500);hudChip(g,F,c.q,cx2+(c.w-chw)/2,cy2+36,chw,HUD_CHIP)}
   else{T(g,hudCap(c.q.lab),cx2,cy2+c.h/2,12,DIM,'left',500);hudChip(g,F,c.q,cx2+c.lw,cy2+(c.h-HUD_CHIP)/2,c.w-c.lw,HUD_CHIP)}});
  g.restore();
  /* the wall: a hairline where the HUD's own edge was */
  g.save();g.globalAlpha=q*m;sg(g,x+w,y+HUD_HEAD+10,x+w,y+H-12,'rgba(255,255,255,.12)',1);g.restore()}
 const pw=F.pages&&F.pages[F.pg||0].pw,pj=pw!=null?F.ix[pw]:null,lit=F.off?0:pj==null?1:F.n[pj]>.5;
 ar(g,x+HUD_PAD+8,y+HUD_HEAD/2+1,6,-Math.PI*.3,Math.PI*1.3,lit?F.a:DIM,1.8);sg(g,x+HUD_PAD+8,y+HUD_HEAD/2-6,x+HUD_PAD+8,y+HUD_HEAD/2+1,lit?F.a:DIM,1.8);
 g.font=`700 12.5px ${SF}`;T(g,sec.t,x+HUD_PAD+24,y+HUD_HEAD/2+1,12.5,INK,'left',700);let hx=x+HUD_PAD+24+g.measureText(sec.t).width+12;
 sp.menus.forEach(q=>{const mwq=hudChipW(F,q);hudChip(g,F,q,hx,y+(HUD_HEAD-HUD_CHIP)/2,mwq,HUD_CHIP);hx+=mwq+6});
 /* More: its arrow points the way the HUD will slide (right to open, back left to close) */
 if(sp.more.length){const bx1=x+W2-HUD_PAD-HUD_XW-4-HUD_MOREW,by=y+(HUD_HEAD-HUD_CHIP)/2,on=!!st.hudMore,d=on?-1:1;rr(g,bx1,by,HUD_MOREW,HUD_CHIP,7,on?A(F.a,.3):'rgba(255,255,255,.09)');pl(g,2,(_,i)=>[bx1+14+(i===1?4*d:0)+(on?4:0),by+HUD_CHIP/2-5+i*5],INK,1.7);T(g,'More',bx1+28,by+HUD_CHIP/2+.5,13,INK,'left',600)}
 const xx=x+W2-HUD_PAD-HUD_XW/2,xy=y+HUD_HEAD/2+1;rr(g,xx-HUD_XW/2,y+(HUD_HEAD-HUD_CHIP)/2,HUD_XW,HUD_CHIP,7,'rgba(255,255,255,.06)');sg(g,xx-5.5,xy-5.5,xx+5.5,xy+5.5,DIM,1.7);sg(g,xx-5.5,xy+5.5,xx+5.5,xy-5.5,DIM,1.7);
 sg(g,x+HUD_PAD,y+HUD_HEAD,x+W2-HUD_PAD,y+HUD_HEAD,'rgba(255,255,255,.1)',1);
 const strip=sec.strip,stripW=strip?strip.w:0;let cx=x+(w-cw.reduce((s,v)=>s+v,0)-stripW)/2;sp.show.forEach((q,i)=>{const k=kinds[i];hudInkPlate(g,cx+2,y+HUD_HEAD+3,cw[i]-4,HUD_CTL-6);hudHand(g,F,q.j,cx,y+HUD_HEAD,cw[i],HUD_CTL);(k==='s'?hudSlider:k==='n'?hudNumber:hudRing)(g,F,q,cx,y+HUD_HEAD,cw[i]);if(i&&k==='s'||i&&kinds[i-1]==='s')sg(g,cx,y+HUD_HEAD+14,cx,y+HUD_HEAD+HUD_CTL-10,'rgba(255,255,255,.08)',1);cx+=cw[i]});
 if(strip){if(sp.show.length)sg(g,cx,y+HUD_HEAD+14,cx,y+HUD_HEAD+HUD_CTL-10,'rgba(255,255,255,.08)',1);strip.draw(g,F,cx,y+HUD_HEAD,stripW,HUD_CTL)}
 sp.toggles.forEach((q,i)=>{const px=x+HUD_PAD+i*(tw+6),py=y+h-HUD_PAD-HUD_FOOT;hudPill(g,F,q,px,py,tw,HUD_FOOT);hudHand(g,F,q.j,px-2,py-2,tw+4,HUD_FOOT+4)});
 g.restore()}
/* a tap on a screen moves the HUD under it (the screen's own touch still runs) */
/* a press on a screen moves the open HUD under it: screens that take touches keep doing what they do, and
   the HUD's own screen takes a press too when nothing else on it does (the lowest touch area) */
/* redraw: a screen's own touch redraws the face itself, and a redraw in the middle of it would cut its drag */
const hudFollow=(F,x,redraw)=>{if(F.hs&&F.hs.hudSec>=0&&F.hs.hudX!==x){F.hs.hudX=x;if(redraw)F.stale=true}};
{const sA=schrome;schrome=function(F,c,k){if(!(F.sp&&!F.bare&&!HUD_SKIP.has(F.name))){sA(F,c,k);return}schromeHud(F,c,k);
 for(const h of F.hits)if(h.ptr&&!h.ptr.__hud){const o=h.ptr;h.ptr={__hud:1,down(F,...a){hudFollow(F,h.x+a[0]);o.down(F,...a)},move:(...a)=>o.move(...a),up:(...a)=>o.up(...a),pinch:o.pinch&&((...a)=>o.pinch(...a))}}
 const big=F.items.filter(i=>i.t==='s').reduce((a,b)=>!a||b.w*b.h>a.w*a.h?b:a,null);
 if(big)F.hits.unshift({x:big.x,y:big.y,w:big.w,h:big.h,ns:1,hudBg:1,ptr:{__hud:1,down(F,lx){hudFollow(F,big.x+lx,true)},move(){},up(){}}})}}
const REBUILT_HUD=FACES.filter(f=>f.sp&&!HUD_SKIP.has(f.name)).map(f=>f.name);
/* the room a screen keeps free along its foot for the HUD (DOWNSHIFT's gear gate, PITCHLINE's notes): the HUD's height
   at rest, so the screen's own touch areas sit above it whether it is open or not */
const hudReserve=F=>F.hudFace?((F.hs&&F.hs.hudGeo?F.hs.hudGeo.ch:HUD_HEAD+HUD_CTL+HUD_FOOT+6+HUD_PAD)+16):0;

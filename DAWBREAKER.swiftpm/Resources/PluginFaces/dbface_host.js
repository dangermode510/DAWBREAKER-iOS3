'use strict';
/* DAWBREAKER: runs one approved plug-in face inside a plug-in window (UI/PluginWebFace.swift).
   The approved files (dbface_engine, f1–f8, sp) load unchanged before this one; tools/pluginfaces
   checks they are byte for byte the approved set. This file only:
   - swaps the demo loop for the slot's real input (fed in from Swift at 32 kHz),
   - re-ranges each control to the plug-in's real parameter and keeps both in step,
   - handles touch exactly as the approved page's full-screen view does. */
(function(){
const post=m=>{try{window.webkit.messageHandlers.dbface.postMessage(m)}catch(e){}};
/* for a face's own code (PRISM EQ's instances panel): a message to the app, and one more repaint */
window.__dbfPost=post;window.__dbfRepaint=()=>{dirty=true};
window.onerror=(msg,src,line)=>{post({t:'error',m:String(msg)+' @'+line});};

/* ---- live sound in place of the demo loop ---- */
BL.fill(0);BR.fill(0);
for(const a of [Hmx,Hmn,Hpk,Hrms,...Hb,fMx,fMn,fPk,fRm,...fB,fMid,fSid])a.fill(0);
tDb.fill(-100);
let total=0;const qe=[0,0,0],qs=[0,0,0],ce=[120,700,4000].map(f=>1-Math.exp(-TAU*f/SR));
function hopE(h){let a=-1,b=1,s=0;const e=[0,0,0,0];for(let i=0;i<HOP;i++){const j=h*HOP+i,x=(BL[j]+BR[j])/2;a=Math.max(a,x);b=Math.min(b,x);s+=x*x;for(let k=0;k<3;k++)qe[k]+=ce[k]*(x-qe[k]);const v=[qe[0],qe[1]-qe[0],qe[2]-qe[1],x-qe[2]];for(let k=0;k<4;k++)e[k]=Math.max(e[k],Math.abs(v[k]))}Hmx[h]=a;Hmn[h]=b;Hpk[h]=Math.max(a,-b);Hrms[h]=Math.sqrt(s/HOP);for(let k=0;k<4;k++)Hb[k][h]=e[k]}
function hopS(h){let a=-1,b=1,s=0,m2=0,s2=0;const e=[0,0,0,0];for(let i=0;i<HF;i++){const j=h*HF+i,l=BL[j],r=BR[j],x=(l+r)/2,d=(l-r)/2;if(x>a)a=x;if(x<b)b=x;s+=x*x;m2+=x*x;s2+=d*d;for(let k=0;k<3;k++)qs[k]+=ce[k]*(x-qs[k]);const v=[qs[0],qs[1]-qs[0],qs[2]-qs[1],x-qs[2]];for(let k=0;k<4;k++)e[k]=Math.max(e[k],Math.abs(v[k]))}fMx[h]=a;fMn[h]=b;fPk[h]=Math.max(a,-b);fRm[h]=Math.sqrt(s/HF);fMid[h]=m2;fSid[h]=s2;for(let k=0;k<4;k++)fB[k][h]=e[k];tDb[h]=db(fPk[h])}
function ingest(f32){const n=f32.length>>1;for(let i=0;i<n;i++){const p=total%LEN;BL[p]=f32[2*i];BR[p]=f32[2*i+1];total++;const q=total%LEN;
  if(q%HF===0){const h=((q===0?LEN:q)/HF)-1;if(h<NFH)hopS(h)}
  if(q%HOP===0){const h=((q===0?LEN:q)/HOP)-1;if(h<NH)hopE(h)}}}
function b64f(s){const b=atob(s),u=new Uint8Array(b.length);for(let i=0;i<b.length;i++)u[i]=b.charCodeAt(i);return new Float32Array(u.buffer)}

/* SUPER SAMPLER's output tap. A fixed 2048-sample window and the engine's existing FFT give
   the same frequency and dB scale as the input spectrum. The transform runs only while its
   comparison page is visible, and only after new output arrived. */
let postWave=null,postBins=null;
let postWrite=0,postRevision=0,postComputed=-1;
function postSpectrum(){
 if(!postWave)return null;
 if(postComputed===postRevision)return postBins;
 postComputed=postRevision;
 for(let i=0;i<NF;i++){
  re[rv[i]]=postWave[(postWrite+i)&(NF-1)]*win[i];im[rv[i]]=0;
 }
 fft();
 for(let b=0;b<NS;b++){
  const lo=uHz(b/NS)/SR*NF,hi=uHz((b+1)/NS)/SR*NF;
  const a0=Math.floor(lo),a1=Math.max(a0+1,Math.ceil(hi));let m=0;
  for(let i=a0;i<=a1&&i<NF/2;i++)m=Math.max(m,re[i]*re[i]+im[i]*im[i]);
  const d=10*Math.log10(m/(NF*NF/16)+1e-10)+(b/NS)*22;
  postBins[b]=cl((d+66)/66);
 }
 return postBins;
}

/* ---- BPM COUNTER: the approved page worked its tempo out once, from the demo loop, and printed
   it. Here the same detector (onsets against a running level, then the same autocorrelation over
   60–200 BPM) runs on the live input twice a second, and the same drawing shows what it finds. */
const BPMD={t:-1,on:new Float32Array(NFH),ac:new Array(141).fill(0),mx:0,bpm:0,sure:0,frac:0,at:0};
function bpmLive(F){const D=BPMD;if(D.t>=0&&S.t-D.t<.5&&S.t>=D.t)return D;D.t=S.t;
 const n=Math.min(NFH,Math.floor(total/HF));let a=0;D.on.fill(0);for(let k=n;k>0;k--){const i=fH(k);a=mix(a,fPk[i],.08);D.on[i]=Math.max(0,fPk[i]-a*1.15)}
 const lo=F.g('MIN BPM'),hi=F.g('MAX BPM');let best=-1,bi=0;for(let b=60;b<=200;b++){const L=Math.round(60/b*SR/HF);let s=0;for(let i=0;i<NFH;i+=2)s+=D.on[i]*(D.on[(i+L)%NFH]+.5*D.on[(i+2*L)%NFH]);D.ac[b-60]=s;if(b>=lo&&b<=hi&&s>best){best=s;bi=b}}
 D.mx=Math.max(...D.ac);if(!(best>0)){D.bpm=0;D.sure=0;return D}
 const y0=D.ac[Math.max(0,bi-61)],y1=D.ac[bi-60],y2=D.ac[Math.min(140,bi-59)],den=y0-2*y1+y2,off=den<0?cl(.5*(y0-y2)/den,-.5,.5):0;
 const bpm=bi+off,kin=b=>[.5,2/3,1,1.5,2].some(r=>Math.abs(b-bi*r)<=Math.max(3,bi*r*.03));let rival=0;for(let b=lo;b<=hi;b++)if(!kin(b))rival=Math.max(rival,D.ac[b-60]);D.sure=Math.round(100*best/(best+rival));
 /* where the beat falls: the comb at this tempo that lines up best with the newest hits */
 const L=60/bpm*SR/HF;let bp=0,bs=-1;for(let f=0;f<L;f++){let s=0;for(let m=0;m<8;m++){const k=Math.round(f+m*L);if(k<n)s+=D.on[fH(k)]}if(s>bs){bs=s;bp=f}}
 D.frac=bp/L;D.bpm=bpm;D.at=S.t;return D}
function bpmFace(F){const D=()=>bpmLive(F),B=()=>{const d=D();if(!d.bpm)return 0;const x=d.frac+(S.t-d.at)*d.bpm/60;return Math.round(S.t*d.bpm/60-x)+x};
 F.lay=F=>C([1,R([1,Sc('Tempo',(g,w,h,F)=>{const d=D(),b=B(),p=Math.exp(-(b%1)*5),c=w/2,cy=h/2,R0=Math.min(w,h)*.43;for(let i=0;i<96;i++){const u=i/96,an=u*TAU-Math.PI/2,on_=d.bpm&&u<(b%4)/4;sg(g,c+Math.cos(an)*R0,cy+Math.sin(an)*R0,c+Math.cos(an)*(R0-(i%24?10:20)),cy+Math.sin(an)*(R0-(i%24?10:20)),on_?F.a:'rgba(255,255,255,.12)',i%24?1.5:2.5)}ci(g,c,cy,R0*.74,A('#ffffff',.02+(d.bpm?p:0)*.05));T(g,d.bpm?d.bpm.toFixed(1):'—',c,cy-6,R0*.5,INK,'center',700);T(g,'BPM',c,cy+R0*.36,15,DIM,'center');T(g,d.bpm?(d.sure>=60?'locked, ':'listening, ')+d.sure+'% sure':'listening',c,cy+R0*.54,12.5,F.b,'center');for(let i=0;i<4;i++)ci(g,c+(i-1.5)*22,cy-R0*.46,5,d.bpm&&Math.floor(b)%4===i?F.a:'rgba(255,255,255,.14)')})],[1.5,C([1,Sc('Hits and the beat grid',(g,w,h,F)=>plot(g,w,h,{l:8,b:20},(pw,ph)=>{const d=D(),b=B(),sec=5,on=d.on;if(d.bpm)for(let i=0;i<8;i++){const x=pw-((b%1)+i)*(60/d.bpm)/sec*pw;if(x>0){sg(g,x,0,x,ph,F.b,1.2);T(g,((Math.floor(b)-i)%4+4)%4+1,x,ph+11,11.5,DIM,'center')}}for(let x=0;x<pw;x+=1.5){const v=on[fH(Math.round((pw-x)/pw*sec*SR/HF))];bx(g,x,ph-v*ph*1.1,1.3,v*ph*1.1,v>.5-F.g('SENSITIVITY')/250?F.a:'rgba(255,255,255,.35)')}const th=(.5-F.g('SENSITIVITY')/250)*ph*1.1;g.setLineDash([6,4]);sg(g,0,ph-th,pw,ph-th,'rgba(255,255,255,.5)');g.setLineDash([])}))],[1,Sc('Tempo candidates',(g,w,h,F)=>plot(g,w,h,{l:8,b:20},(pw,ph)=>{const d=D(),lo=F.g('MIN BPM'),hi=F.g('MAX BPM'),X0=b=>(b-lo)/(hi-lo)*pw;if(d.mx>0)clip(g,pw,ph,()=>pl(g,140,(u,i)=>[X0(60+i),ph-d.ac[i]/d.mx*ph*.9],F.a,1.8,ph,A(F.a,.2)));if(d.bpm){sg(g,X0(d.bpm),0,X0(d.bpm),ph,'#fff',1.4);T(g,''+Math.round(d.bpm),X0(d.bpm)+6,12,13,INK)}for(let b=Math.ceil(lo/20)*20;b<=hi;b+=20)T(g,b,X0(b),ph+11,11,DIM,'center',500)}))])])],[150,Pl('',['SENSITIVITY','MIN BPM','MAX BPM'],{big:42})]);F.stale=true}

/* ---- the one face ---- */
/* Crayon Session: use the very same live paths and parameter hit map. Pigment
   is selected at the Canvas paint boundary, with a small stationary wax tile
   per solid stroke colour. No image of a face, readback, or frame-wide filter.
   The pinned face sources and their normal paint are left untouched. */
let crayon=false;
const crayonPaper=[250,236,211], crayonInk=[66,40,72];
const waxContexts=new WeakSet(), waxTiles=new Map(), waxColours=new Map();
function waxRGB(c,stroke=false,text=false){
 if(typeof c!=='string')return c;
 const key=c+'|'+stroke+'|'+text;if(waxColours.has(key))return waxColours.get(key);
 let m=c.trim().match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i), rgb, alpha=1;
 if(m){let h=m[1];if(h.length===3)h=[...h].map(v=>v+v).join('');rgb=[0,2,4].map(i=>parseInt(h.slice(i,i+2),16))}
 else if((m=c.match(/^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)$/i))){rgb=m.slice(1,4).map(Number);alpha=m[4]==null?1:Number(m[4])}
 else if(c==='white')rgb=[255,255,255];else if(c==='black')rgb=[0,0,0];else return c;
 const a=rgb.map(v=>v/255),hi=Math.max(...a),lo=Math.min(...a),l=(a[0]+a[1]+a[2])/3;
 const between=(x,y,t)=>x.map((v,i)=>v+(y[i]-v)*t);
 let q;
 if(hi-lo<.14||hi<.18){
  if(text)q=between(crayonInk,[103,75,87],1-l);
  else if(stroke)q=between(crayonInk,crayonPaper,cl((.52-l)*1.8,0,.7));
  else if(l<.25)q=between(crayonPaper,[226,204,176],cl(l*3.1));
  else q=between(crayonPaper,crayonInk,Math.min(.92,(l-.16)*1.08));
 }else{const t=((stroke||text) ? .81 : .9)/Math.max(.25,hi);q=a.map(v=>255*Math.max(.02,(v-lo*.63)*t))}
 const result='rgba('+q.map(v=>Math.round(v)).join(',')+','+cl(alpha)+')';
 if(waxColours.size>=512)waxColours.clear();
 waxColours.set(key,result);return result;
}
function waxStroke(g,c){
 const m=c.match(/^rgba\((\d+),(\d+),(\d+),1\)$/);
 if(!m)return c; // keep gradients and alpha-sensitive analysis fills exact
 if(waxTiles.has(c))return waxTiles.get(c);
 if(waxTiles.size>=96)return c; // dynamic colours never churn the tile cache
 const tile=document.createElement('canvas');tile.width=24;tile.height=24;
 const t=tile.getContext('2d');t.fillStyle=c;t.fillRect(0,0,24,24);
 const light=(+m[1]+ +m[2]+ +m[3])/3>190;
 t.fillStyle=light?'rgba(133,82,50,.085)':'rgba(250,236,211,.28)';
 for(let y=0;y<24;y++)for(let x=0;x<24;x++){
  const tooth=((Math.imul(x+1,1597334677)^Math.imul(y+1,3812015801))>>>0)%23;
  if(tooth<5)t.fillRect(x,y,1,1);
 }
 const pattern=g.createPattern(tile,'repeat');if(!pattern)return c;
 waxTiles.set(c,pattern);return pattern;
}
function waxContext(canvas){
 if(!canvas)return;
 const g=canvas.getContext('2d');
 if(waxContexts.has(g))return;
 waxContexts.add(g);
 const proto=CanvasRenderingContext2D.prototype, raw={}, stack=[];
 for(const prop of ['fillStyle','strokeStyle']){
  const d=Object.getOwnPropertyDescriptor(proto,prop);if(!d||!d.set||!d.get)continue;
  raw[prop]=d.get.call(g);
  Object.defineProperty(g,prop,{configurable:true,get(){return crayon?raw[prop]:d.get.call(g)},set(v){
   raw[prop]=v;
   if(!crayon||typeof v!=='string'||g.globalCompositeOperation==='destination-out'){d.set.call(g,v);return}
   const col=waxRGB(v,prop==='strokeStyle');
   d.set.call(g,waxStroke(g,col));
  }});
 }
 const save=g.save.bind(g),restore=g.restore.bind(g);
 g.save=()=>{stack.push([raw.fillStyle,raw.strokeStyle]);save()};
 g.restore=()=>{const state=stack.pop();if(state){raw.fillStyle=state[0];raw.strokeStyle=state[1]}restore()};
 // Gradients use the same local pigment conversion. Their geometry and stop
 // locations are untouched.
 for(const name of ['createLinearGradient','createRadialGradient']){
  const make=g[name].bind(g);g[name]=(...args)=>{
   const gradient=make(...args);if(crayon){const add=gradient.addColorStop.bind(gradient);gradient.addColorStop=(offset,c)=>add(offset,waxRGB(c))}
   return gradient;
  };
 }
 const draw=g.fillText.bind(g);
 g.fillText=(string,x,y,maxWidth)=>{
  if(!crayon){if(maxWidth==null)draw(string,x,y);else draw(string,x,y,maxWidth);return}
  const paint=Object.getOwnPropertyDescriptor(proto,'fillStyle'), col=g.fillStyle, old=paint.get.call(g), font=g.font;
  const width=g.measureText(string).width;
  const px=font.match(/(?:[\d.]+)px/);
  if(px)g.font='600 '+px[0]+' "Chalkboard SE", "Comic Sans MS", sans-serif';
  paint.set.call(g,waxRGB(col,false,true));
  draw(string,x,y,Math.max(1,Math.min(maxWidth??Infinity,width||1)));
  paint.set.call(g,old);g.font=font;
 };
}
let F=null,cv=null,ch=document.createElement('canvas'),fs=1,k=1,dirty=true,fresh=false;
let sent=[];const bound={},scale={};let held=-1,gesture=0;
const inv=(p,v)=>p.k==='s'?v/Math.max(1,p.o.length-1):p.k==='t'?(v>=.5?1:0):p.lg?Math.log(Math.max(v,1e-9)/p.lo)/Math.log(p.hi/p.lo):(v-p.lo)/((p.hi-p.lo)||1);
/* The face takes the window's whole shape: drawn at the scale that fits 1250 × 750 into the window, with
   the rest of the width or height given to its layout (SW × SH), so screens and graphs grow and the
   controls keep their size whichever way the window is dragged. Faces with a fixed shape of their own
   (F.fixed) keep 1250 × 750 and are fitted inside. */
function size(){const vw=Math.max(1,innerWidth),vh=Math.max(1,innerHeight),u=Math.min(vw/1250,vh/750),free=!(F&&F.fixed);
 SW=free?vw/u:1250;SH=free?vh/u:750;const cw=free?vw:1250*u,chh=free?vh:750*u;fs=cw/W;const d=Math.min(devicePixelRatio||1,3);
 cv.width=Math.round(cw*d);cv.height=Math.round(chh*d);cv.style.width=cw+'px';cv.style.height=chh+'px';cv.style.left=(vw-cw)/2+'px';cv.style.top=(vh-chh)/2+'px';k=cv.width/W;ch=document.createElement('canvas');if(crayon){waxContext(cv);waxContext(ch)}if(F)F.stale=true;dirty=true}
/* a knob on a stepped parameter (DOWNSHIFT's FADE IN) reads the step's own name */
const show0=show;show=function(p,n){return p.nm?p.nm[Math.round(val(p,n))]:show0(p,n)};

/* ---- a face whose whole state is the plug-in's (PRISM EQ's bands and modes) ---- */
const EK=['phase','res','chr','an','ares','spd','arg','tlt','rng','piano','gq','ag','inv','solo'],KN=['SCALE','OUTPUT','PAN'];
let stOK=false,stSent='';
function stGet(){
 const E=F.E;
 // Use the patch writer's first-free slot before a newly drawn band can open a menu.
 if(E.bands.some(b=>b.s==null)){
   const used=new Set(E.bands.map(b=>b.s));
   let slot=0;
   for(const band of E.bands){
     if(band.s!=null)continue;
     while(used.has(slot))slot++;
     band.s=slot++;
   }
 }
 const state={bands:E.bands.map(b=>({...b})),k:{}};
 for(const key of EK)state[key]=E[key]??null;
 for(const label of KN)if(F.ix[label]!=null)state.k[label]=F.g(label);
 return state;
}
function stSend(){if(!stOK||!F||!F.E)return;const o=stGet(),t=JSON.stringify(o);if(t===stSent)return;stSent=t;if(gesture)post({t:'state',e:o})}
let tempo=0,beat0=null;
function sendChanges(){if(!F)return;syncWired();stSend();for(let j=0;j<F.P.length;j++){const n=F.n[j];if(n===sent[j])continue;sent[j]=n;const p=F.P[j];if(bound[p.l])post({t:'set',l:p.l,v:val(p,n)/(scale[p.l]||1)});else if(j===keyJ)post({t:'key',i:val(p,n)})}
  const w=F.wet;if(w!=null&&w!==sent.wet){sent.wet=w;post({t:'wet',v:w})}if(F.off!==sent.off){sent.off=F.off;post({t:'off',v:!!F.off})}}
window.__dbf={
 clearFrost(enabled){const next=!!enabled;if(next===!!window.__dbfClearFrost)return;window.__dbfClearFrost=next;if(F)F.stale=true;dirty=true},
 theme(enabled){
  const next=!!enabled;if(next===crayon)return;
  crayon=next;if(crayon){waxContext(cv);waxContext(ch)}
  if(F)F.stale=true;dirty=true;
 },
 /* PRISM EQ: the song's PRISM EQs for the instances panel (UI/PrismInstanceFeed.swift) */
 /* PRISM EQ: what the processor measures (UI/PrismFaceLive.swift): analyzer, key, movement, levels */
 prismLive(o){if(!F||F.name!=='PRISM EQ'||!F.E)return;o.n=((F.live&&F.live.n)||0)+1;o.at=performance.now();F.live=o;dirty=true},
 /* PRISM EQ's side chain menu: None, the inputs, the song's tracks and auxes, and the slot's pick */
 prismKeys(names,i){if(!F||F.name!=='PRISM EQ'||!F.E)return;F.scn=names;F.E.sc=i;F.stale=true;dirty=true},
 others(list){if(F&&F.name==='PRISM EQ'){if(!F.oth||F.oth.length!==list.length)F.stale=true;F.oth=list;dirty=true}},
 open(name,real){F=FACES.find(f=>f.name===name);if(!F){post({t:'error',m:'no face '+name});return}
  if(cv)size();
  if(F.name==='SUPER SAMPLER'){postWave=new Float32Array(NF);postBins=new Float32Array(NS)}
  if(F.name==='BPM COUNTER')bpmFace(F);
  wire(F);
  post({t:'params',p:F.P.map(p=>({k:p.k,l:p.l,lo:p.lo,hi:p.hi,n:p.o?p.o.length:null}))});},
 /* real: {label:{lo,hi,d,v,o,sc,lg}} for the labels the plug-in has */
 bind(real){for(const[l,r]of Object.entries(real)){const j=F.ix[l];if(j==null)continue;const p=F.P[j];bound[l]=1;scale[l]=r.sc||1;
   if(p.k==='k'){p.lo=r.lo*(r.sc||1);p.hi=r.hi*(r.sc||1);p.lg=!!(p.lg&&p.lo>0);if(r.o){p.nm=r.o;p.lg=false;p.u='int'}}
   else if(p.k==='s'&&r.o&&r.o.length!==p.o.length)p.o=r.o;
   p.d=Math.min(1,Math.max(0,inv(p,r.d*(r.sc||1))));F.n[j]=Math.min(1,Math.max(0,inv(p,r.v*(r.sc||1))));sent[j]=F.n[j]}
  for(const m of MIR)if(m.F===F&&bound[F.P[m.j].l])putMirror(m.j);
  F.stale=true;dirty=true;post({t:'bound',n:Object.keys(bound).length,of:F.P.length});},
 /* the plug-in's values now (preset, automation, undo); a control under the finger keeps its own */
 values(vs){for(const[l,v]of Object.entries(vs)){const j=F.ix[l];if(j==null||j===held)continue;const n=Math.min(1,Math.max(0,inv(F.P[j],v*(scale[l]||1))));if(Math.abs(n-F.n[j])>1e-6){F.n[j]=n;sent[j]=n;putMirror(j);F.stale=true;dirty=true}}},
 slot(off,wet){if(F.off!==off){F.off=off;sent.off=off;F.stale=true;dirty=true}if(wet!=null&&F.wet!==wet){F.wet=wet;sent.wet=wet;F.stale=true;dirty=true}},
 compare(onB){if(F&&F.ab!==onB){F.ab=onB;F.stale=true;dirty=true}},
 /* PRISM EQ: the plug-in's bands, modes and output knobs (UI/PluginFaceSources.swift) */
 /* A band keeps its object (matched by slot) when the app's state comes back: an open Shape or
    Slope menu holds the band it opened on, and the app sends the state after every touch. */
 state(e){if(!F||!F.E)return;const E=F.E;if(e.bands){
   const selected=E.bands[E.sel],multi=E.multi.map(i=>E.bands[i]);
   const was=new Map(E.bands.filter(b=>b.s!=null).map(b=>[b.s,b]));
   E.bands=e.bands.map(b=>{const o=was.get(b.s);was.delete(b.s);if(!o)return Object.assign({},b);for(const x of Object.keys(o))delete o[x];return Object.assign(o,b)});
   E.sel=E.bands.indexOf(selected);
   E.multi=multi.map(b=>E.bands.indexOf(b)).filter(i=>i>=0);
   if(selected && E.sel<0)F.menu=null;
 }for(const x of EK)if(x in e)E[x]=e[x]==null?undefined:e[x];
  if(E.sel>=E.bands.length)E.sel=-1;E.multi=E.multi.filter(i=>i<E.bands.length);
  if(e.k)for(const[l,v]of Object.entries(e.k)){const j=F.ix[l];if(j!=null)F.n[j]=Math.min(1,Math.max(0,inv(F.P[j],v)))}
  F.ver++;if(F.st)F.st.cf=null;stOK=true;F.stale=true;dirty=true;paint(F,cv,ch,k);stSent=JSON.stringify(stGet())},
 /* Insta-Master's hand on a control (UI/PluginWebFace.swift): the face turns to the control's page
    and HUD section (More opens if it waits there, dbface_hud.js) and rings it; null lets go */
 hand(l){if(!F)return;const j=l==null?-1:(F.ix[l]??-1);F.hand=j;F.handSeen=null;
  if(j>=0){const has=it=>!!it&&((it.t==='r'||it.t==='c')?it.k.some(k=>has(k[1])):(it.labs||[]).some(s=>LB(s)[0]===l));
   if(F.pages){const cur=F.pg||0;if(!has(F.pages[cur].l(F))){const i=F.pages.findIndex(p=>has(p.l(F)));if(i>=0)F.pg=i}}
   if(typeof hudSections==='function'){const st=F.hs||(F.hs={}),s=hudSections(F,F.pages?F.pages[F.pg||0].l(F):F.lay(F)).findIndex(x=>x.items.some(q=>q.j===j));if(s>=0){st.hudSec=s;st.hudX=null}}}
  F.stale=true;dirty=true},
 /* the song's tempo: the faces' beat-timed drawing runs at it instead of the demo's */
 tempo(b){tempo=b>0?b:0},
 /* what the face draws that the song keeps (Model/PluginFaceExtras.swift); only the keys that changed */
 extras(x){const X=F&&EXT[F.name];if(!X||!F.E)return;X.set(F,x);for(const[k,v]of Object.entries(x))exSent[k]=JSON.stringify(v);exOK=true;F.ver=(F.ver||0)+1;F.stale=true;dirty=true},
 /* the face's note line (FINISHER: the reference it learned from) */
 note(t){if(F&&F.right){F.right=[F.right[0],t];F.stale=true;dirty=true}},
 /* the sidechain menu: the song's tracks and auxes (None first) and the one the slot keys from */
 keys(l,names,i){const j=F.ix[l];if(j==null)return;const p=F.P[j];p.o=names;F.n[j]=names.length>1?i/(names.length-1):0;sent[j]=F.n[j];keyJ=j;F.stale=true;dirty=true},
 /* a MIDI FX has no sound: its face's clock runs on n silent sample pairs */
 idle(n){ingest(new Float32Array(2*n));fresh=true},
 feed(s){ingest(b64f(s));fresh=true},
 output(s){if(!F||F.name!=='SUPER SAMPLER')return;const a=b64f(s);
  for(let i=0;i+1<a.length;i+=2)postWave[postWrite++&(NF-1)]=(a[i]+a[i+1])*.5;
  postRevision++},
 postSpectrum(){return postSpectrum()},
 ingest(f32){ingest(f32);fresh=true}
};


/* ---- controls the design keeps in its own state, tied to real parameters ----
   mirrors: a parameter the face draws from its own state (DETONATOR's steps live in F.E.s); the
   face gets a hidden control of the parameter's name so it binds, and the two are kept in step.
   proxies: one panel control that edits whichever parameter is picked (TAPGRID's LEVEL, PAN, TONE
   and PITCH edit the selected tap's). Both only run once the plug-in has bound the parameter. */
const MIR=[],PRX=[];
function mirror(F,l,lo,hi,get,put){const p={k:'k',l,lo,hi,u:'',lg:false,d:0};F.P.push(p);const j=F.P.length-1;F.ix[l]=j;p.d=Math.min(1,Math.max(0,inv(p,get(F))));F.n[j]=p.d;MIR.push({F,j,get,put})}
function hidden(F,l,lo,hi){const p={k:'k',l,lo,hi,u:'',lg:false,d:0};F.P.push(p);F.ix[l]=F.P.length-1;F.n.push(0)}
function proxy(F,l,target){const j=F.ix[l];if(j!=null)PRX.push({F,j,target,last:null,tl:null})}
function wire(F){if(F.wired)return;F.wired=1;acts(F);
 /* TIMEBOMB's PATTERN picks the shown slot's factory TIME or VOLUME pattern (SLOT n TIME / VOLUME) */
 if(F.name==='TIMEBOMB'){for(let s=1;s<=12;s++)for(const k of['TIME','VOLUME'])hidden(F,'SLOT '+s+' '+k,0,36);proxy(F,'PATTERN',F=>'SLOT '+(F.g('SLOT')+1)+' '+(F.tab.tb?'VOLUME':'TIME'))}
 if(F.name==='DETONATOR')['FILTER','DRIVE','PAN','GATE'].forEach((l,r)=>{for(let i=0;i<16;i++)mirror(F,l+' STEP '+(i+1),r===2?-100:0,100,F=>F.E.s[r][i]*100,(F,v)=>{F.E.s[r][i]=v/100})});
 if(F.name==='TAPGRID'||F.name==='MULTI-TAP DESIGNER'){const sel=F=>Math.max(1,Math.min(Math.round(F.g('TAPS')),Math.round(F.g('TAP'))));for(const l of['LEVEL','PAN','TONE','PITCH'])proxy(F,l,F=>'T'+sel(F)+' '+l)}}
/* keys that do something once in the plug-in: the face's own part (a meter's drawn history
   cleared) still runs where it is honest; the design's stand-ins (a made-up ping time, a made-up
   alignment) never do: the plug-in measures and its parameters come back as values. */
const ACT={'LUFS METER':{RESET:1},'LEVEL METER':{'RESET PEAK · CLIP':1},'OUTPOST':{PING:0},'I/O':{PING:0},'LOCKSTEP':{ANALYZE:0},
 'MIRROR EQ':{'IMPORT AUDIO':1},'DUST':{'IMPORT AUDIO':0},'FRACTURE':{CLEAR:2,RANDOM:2},'TIMEBOMB':{CLEAR:2}};
/* 2: the face's own edit of what it draws (FRACTURE's CLEAR and RANDOM, TIMEBOMB's CLEAR), saved like a drawn one */
function acts(F){for(const[l,keep]of Object.entries(ACT[F.name]||{})){const j=F.ix[l];if(j==null)continue;const p=F.P[j],own=p.act;
 p.act=keep===2?F=>{own&&own(F);F.ver=(F.ver||0)+1;extrasNow(F)}:F=>{if(keep&&own)own(F);post({t:'act',a:l})}}}

/* ---- what the face draws that the song keeps (Model/PluginFaceExtras.swift): FRACTURE's patterns,
   PULSE's drawn curves, TIMEBOMB's lines. The song's come in with __dbf.extras; a touch that edits
   them sends the keys it changed when it ends. */
const chunk=(a,n)=>{const o=[];for(let i=0;i+n<=a.length;i+=n)o.push(a.slice(i,i+n));return o};
const PLN=['VOLUME','PAN','FILTER','PITCH'];
/* PULSE plays a drawn curve as up to 32 points: the face's own points when they are all straight, else the curve read at 32 places */
const pulsePts=l=>l.length<=32&&l.every(q=>!q[3])?l.flatMap(q=>[q[0],q[1]]):Array.from({length:32},(_,k)=>[k/31,cl(cev(l,k/31))]).flat();
const EXT={
 FRACTURE:{get:F=>Object.fromEntries(F.E.p.map((p,q)=>['p'+q,p.flatMap(c=>[c.m,c.c,c.r])])),
  set:(F,x)=>{for(let q=0;q<4;q++){const a=x['p'+q];if(a&&a.length===48)F.E.p[q]=chunk(a,3).map(([m,c,r])=>({m,c,r}))}}},
 PULSE:{get:F=>{const o={};PLN.forEach((l,i)=>{if(F.g(l+' SHAPE')===0){o['l'+i]=F.E.l[i].flat();o['pts'+i]=pulsePts(F.E.l[i])}});return o},
  set:(F,x)=>{PLN.forEach((l,i)=>{const a=x['l'+i];if(a&&F.g(l+' SHAPE')===0)F.E.l[i]=chunk(a,4)})}},
 TIMEBOMB:{get:F=>{const o={};for(let s=0;s<12;s++){o['t'+s]=F.E.t[s].flat();o['v'+s]=F.E.v[s].flat()}return o},
  set:(F,x)=>{for(let s=0;s<12;s++){if(x['t'+s])F.E.t[s]=chunk(x['t'+s],4);if(x['v'+s])F.E.v[s]=chunk(x['v'+s],4)}F.E.pt=Math.round(F.g('PATTERN'))}}};
let exSent={},exTouch=false,exOK=false;
function extrasNow(F){const X=EXT[F.name];if(!X||!exOK||!F.E)return;const x=X.get(F),out={};let n=0;for(const[k,v]of Object.entries(x)){const t=JSON.stringify(v);if(exSent[k]!==t){exSent[k]=t;out[k]=v;n++}}if(n)post({t:'extras',x:out})}
/* the sidechain menu lists the song's tracks (UI/PluginWebFace.swift); a pick keys the slot */
let keyJ=-1;
function syncWired(){if(!F)return;
 /* PRISM EQ's instances panel: the app sends the song's PRISM EQs (__dbf.others) while it is open */
 if(F.name==='PRISM EQ'&&F.E&&!!F.E.inst!==!!F.instSent){F.instSent=!!F.E.inst;post({t:'act',a:'INSTANCES',v:F.instSent?1:0})}
 for(const m of MIR){if(m.F!==F||!bound[F.P[m.j].l])continue;const n=Math.min(1,Math.max(0,inv(F.P[m.j],m.get(F))));if(Math.abs(n-F.n[m.j])>1e-9)F.n[m.j]=n}
 for(const m of PRX){if(m.F!==F)continue;const tl=m.target(F),tj=F.ix[tl];if(tj==null||!bound[tl])continue;const P=F.P[m.j],T=F.P[tj];
  if(m.last!=null&&m.tl===tl&&F.n[m.j]!==m.last)F.n[tj]=Math.min(1,Math.max(0,inv(T,val(P,F.n[m.j]))));
  else F.n[m.j]=Math.min(1,Math.max(0,inv(P,val(T,F.n[tj]))));m.last=F.n[m.j];m.tl=tl}}
function putMirror(j){const m=MIR.find(m=>m.F===F&&m.j===j);if(m){m.put(F,val(F.P[j],F.n[j]));F.ver=(F.ver||0)+1}}

/* ---- screen parts the design draws as the plug-in's settings, made to answer touch ----
   Added after the face lays itself out (schrome), to the screens that have no touch of their own:
   the crossovers on a bands display and the frequency lines on a spectrum drag sideways, DOWNSHIFT's
   gear stick slots into each gear, SWINGSHIFT's swung row moves the off-beat, TAPGRID's pads pick
   a tap (and add taps up to it). */
const BX={l:32},LINES={'QUADPRESS':[['Bands',['X1','X2','X3'],{...BX,tab:'qb'}]],'SCORCH':[['Bands',['CROSSOVER 1','CROSSOVER 2','CROSSOVER 3'],{...BX,amt:b=>'DRIVE '+(b+1)}]],
 'BLAST RADIUS':[['Bands',['CROSSOVER 1','CROSSOVER 2','CROSSOVER 3'],{...BX,amt:b=>'WIDTH '+(b+1)}]],'COLOR GLOW':[['Bands',['LOW XOVER','HIGH XOVER'],{...BX,amt:b=>['LOW','MID','HIGH'][b]+' DRIVE'}]],'MULTIPRESSOR':[['Crossovers',['LOW X','HIGH X'],BX]],
 'FINISHER':[['Bands',['DX1','DX2','DX3'],{...BX,pg:1,t0:'Bands'}],['Bands',['EX1','EX2','EX3'],{...BX,pg:2}],['Width',['IX1','IX2','IX3'],{...BX,pg:3,t0:'Width'}]],'DEFUSE':[['Resonances',['FOCUS LOW','FOCUS HIGH']]],'DOWNSHIFT':[['Band',['BAND LOW','BAND HIGH']]],
 /* SUPER SAMPLER's spectrum is cut at half the sample rate: the cut follows the finger */
 'SUPER SAMPLER':[['Spectrum',['RATE'],{k:2}]]};
const setV=(F,l,v)=>{const j=F.ix[l];if(j!=null)F.n[j]=Math.min(1,Math.max(0,inv(F.P[j],v)))};
/* lines on a frequency display: the nearest one (within reach) follows the finger sideways; with
   several, each stays between its neighbours. A press between lines picks that band (tab). pg: on
   that page only; t0: only while the screen shows its first view (the bands, not their history). */
function hzPtr(labs,o={}){const L=o.l??34,R=o.r??8,k=o.k||1,PX=(x,w)=>{const pw=w-12-L-R;return[(x-6-L)/pw,pw]},at=(F,l)=>hzU(F.g(l)/k);
 return{down(F,x,y,w,h){F.st.xo=null;F.st.av=null;if(o.t0&&F.tab[o.t0])return;const[u,pw]=PX(x,w);let b=-1,bd=labs.length>1?26:1e9;labs.forEach((l,i)=>{const d=Math.abs(at(F,l)-u)*pw;if(d<bd){bd=d;b=i}});F.st.xo=b;
   if(b<0&&o.tab){let t=0;while(t<labs.length&&u>at(F,labs[t]))t++;F.tab[o.tab]=t;F.stale=true}
   /* between the lines: up and down sets that band's amount (COLOR GLOW's DRIVE, SCORCH's DRIVE, BLAST RADIUS's WIDTH) */
   else if(b<0&&o.amt){let t=0;while(t<labs.length&&u>at(F,labs[t]))t++;const j=F.ix[o.amt(t)];if(j!=null)F.st.av={j,y0:y,n0:F.n[j],h:Math.max(40,h-30)}}else this.move(F,x,y,w,h)},
  move(F,x,y,w,h){const a=F.st.av;if(a&&F.st.xo<0){F.n[a.j]=Math.min(1,Math.max(0,a.n0+(a.y0-y)/a.h));return}const b=F.st.xo;if(b==null||b<0)return;const[u]=PX(x,w),p=F.P[F.ix[labs[b]]],gap=1.08;
   let f=uHz(Math.min(1,Math.max(0,u)))*k;if(b>0)f=Math.max(f,F.g(labs[b-1])*gap);if(b<labs.length-1)f=Math.min(f,F.g(labs[b+1])/gap);setV(F,labs[b],Math.min(p.hi,Math.max(p.lo,f)))},
  up(F){F.st.xo=null;F.st.av=null}}}
/* SWINGSHIFT: sideways on the swung row moves the off-beat (SWING, straight at 50 %) */
const swingPtr={down(F,x,y,w,h){this.move(F,x,y,w,h)},move(F,x,y,w,h){const pw=w-12-60-8,u=(x-6-60)/pw,n=(F.g('GRID')?4:2)*4,r=u*n/2-Math.floor(u*n/2),p=F.P[F.ix.SWING];setV(F,'SWING',Math.min(p.hi,Math.max(p.lo,r*100)))},up(){}};
const gearPtr={down(F,x,y,w,h){this.move(F,x,y,w,h)},move(F,x,y,w,h){const W0=w-12,H0=h-12,X=x-6,Y=y-6,{py,ph}=downshiftRoom(F,H0),
  P0=[[W0/2,py+ph*.2],[W0/2-W0*.28,py+ph*.8],[W0/2+W0*.28,py+ph*.8]],mid=py+ph/2;
  /* the stick moves along the gate: across the middle, then up or down a slot */
  let g=-1;if(Math.abs(Y-mid)>ph*.12){let bd=1e9;P0.forEach((q,i)=>{const d=Math.abs(q[0]-X)+(Y<mid===(i===0)?0:1e6);if(d<bd){bd=d;g=i}})}
  if(g>=0&&Math.abs(P0[g][0]-X)<W0*.16){const j=F.ix.GEAR;F.n[j]=g/(F.P[j].o.length-1)}},up(){}};
const padPtr=ty=>({down(F,x,y,w,h){const W0=w-12,H0=h-ty-6,cw=(W0-4)/13,hh=H0/2-4,X=x-6,Y=y-6,i=Math.floor((X-2)/cw)+13*(Y>2+hh+3?1:0);if(i<0||i>25)return;
  if(i+1>Math.round(F.g('TAPS')))setV(F,'TAPS',i+1);setV(F,'TAP',i+1)},move(){},up(){}});
/* A face with `bare` set (PRISM EQ) has no title strip: no name, preset, A / B, Undo, Dry / wet
   or power (the window bar has them), and its layout starts at the top of the panel. */
function schromeBare(F,c,k){const g=c.getContext('2d');g.setTransform(k*W/SW,0,0,k*W/SW,0,0);g.clearRect(0,0,SW,SH);F.hits=[];F.items=[];
 bx(g,0,0,SW,SH,gv(g,0,SH,'#5d7287','#2a3846','#0d131a'));bx(g,0,0,SW,SH,gr(g,SW*.2,0,700,'rgba(210,225,240,.22)','rgba(210,225,240,0)'));
 g.save();g.shadowColor='rgba(0,0,0,.6)';g.shadowBlur=30;g.shadowOffsetY=12;rr(g,12,10,SW-24,SH-24,20,'rgba(22,25,30,.86)');g.restore();rr(g,12,10,SW-24,SH-24,20,gv(g,10,320,'rgba(255,255,255,.10)','rgba(255,255,255,0)'));g.beginPath();g.roundRect(12.5,10.5,SW-25,SH-25,20);g.strokeStyle=gv(g,10,SH,'rgba(255,255,255,.5)','rgba(255,255,255,.09)','rgba(255,255,255,.2)');g.lineWidth=1.2;g.stroke();
 const top=22,L=F.pages?F.pages[F.pg||0].l(F):F.lay(F);place(F,L,26,top,SW-52,SH-24-top);
 for(const it of F.items){if(it.t==='s'){well(g,it.x,it.y,it.w,it.h,10);it.ty=0;if(it.title||it.tabs){it.ty=28;if(!it.tabs)T(g,it.title||'',it.x+13,it.y+16,12,DIM,'left',600);if(it.tabs){const id=it.id||it.title;g.font=`600 12px ${SF}`;let tx2=it.x+it.w-8;const cur=F.tab[id]||0;for(let i=it.tabs.length-1;i>=0;i--){g.font=`600 12px ${SF}`;const tw=g.measureText(it.tabs[i]).width+20;tx2-=tw+4;key(g,tx2,it.y+5,tw,24,it.tabs[i],i===cur,F.a,12);F.hits.push({x:tx2-2,y:it.y-2,w:tw+4,h:38,ns:1,fn:()=>F.tab[id]=i})}it.ty=34;g.font=`600 12px ${SF}`;if(it.title&&it.x+13+g.measureText(it.title).width<tx2-6)T(g,it.title,it.x+13,it.y+17,12,DIM,'left',600)}}if(it.ptr)F.hits.push({x:it.x,y:it.y,w:it.w,h:it.h,ns:1,ptr:it.ptr});if(it.drag)F.hits.push({x:it.x,y:it.y+it.ty,w:it.w,h:it.h-it.ty,sd:it.drag})}
  else{pane(g,it.x,it.y,it.w,it.h,10);let y=it.y+4,h=it.h-8;if(it.title){T(g,it.title,it.x+13,it.y+15,12,INK,'left',700);y+=20;h-=20}if(it.keys){const id=it.id,kw=(it.w-16)/it.keys.length;it.keys.forEach((t,i)=>{key(g,it.x+8+i*kw,y+2,kw-5,28,t,(F.tab[id]||0)===i,F.a,12.5);F.hits.push({x:it.x+8+i*kw,y:y-4,w:kw,h:40,ns:1,fn:()=>F.tab[id]=i})});y+=36;h-=36}
   if(it.labs){const cols=it.cols||it.labs.length,rows=Math.ceil(it.labs.length/cols),cw=(it.w-12)/cols,ch=h/rows;it.labs.forEach((s,i)=>{const[a,b]=LB(s);const j=F.ix[a];if(j==null){if(a)console.error(F.name,'no param',a);return}const q={j,x:it.x+6+cw*(i%cols),y:y+ch*Math.floor(i/cols),w:cw,h:ch,big:it.big,sl:it.sl,vert:it.vert};const done=sctl(g,F,q,b);if(!done)F.hits.push(q)})}
   if(it.extra)it.extra(g,F,it.x,y,it.w,h)}}}
const schrome0=schrome;schrome=function(F,c,k){if(F.bare)schromeBare(F,c,k);else schrome0(F,c,k);
 const add=(it,ptr)=>{if(!F.hits.some(h=>h.x===it.x&&h.y===it.y&&(h.ptr||h.sd)&&!h.hudBg))F.hits.push({x:it.x,y:it.y,w:it.w,h:it.h,ns:1,ptr})};
 for(const[t,labs,o={}]of LINES[F.name]||[])if((o.pg??(F.pg||0))===(F.pg||0)&&labs.every(l=>F.ix[l]!=null))for(const it of F.items)if(it.t==='s'&&it.title===t)add(it,hzPtr(labs,o));
 if(F.name==='SWINGSHIFT'&&F.ix.SWING!=null){const it=F.items.find(it=>it.t==='s'&&it.title==='Straight and swung');if(it)add(it,swingPtr)}
 if(F.name==='DOWNSHIFT'&&F.ix.GEAR!=null){const it=F.items.find(it=>it.t==='s'&&!it.title&&!it.tabs);if(it)add(it,gearPtr)}
 if(F.name==='TAPGRID'){const it=F.items.find(it=>it.t==='s'&&it.title==='Taps');if(it)add(it,padPtr(it.ty||6))}
 /* TIMEBOMB's scratch wheel turns the sound back while it is held (how far, in beats, as the face shows it) */
 if(F.name==='TIMEBOMB'){const it=F.items.find(it=>it.t==='s'&&it.title==='Scratch'),h=it&&F.hits.find(z=>z.ptr&&z.x===it.x&&z.y===it.y);
  if(h){const o=h.ptr,jog=()=>post({t:'act',a:'JOG',v:Math.max(0,-(F.st.jog||0)/TAU*[1,2,4,8][F.g('LENGTH')]/2)});
   h.ptr=o.__w||(o.__w={down(F,...a){o.down(F,...a);jog()},move(F,...a){o.move(F,...a);jog()},up(F,...a){o.up(F,...a);post({t:'act',a:'JOG',v:-1})}})}}
 if(F.name==='MANGLE'&&F.ix.ORDER!=null){const it=F.items.find(it=>it.t==='s'&&it.title==='Drive, filter, squash, thump');if(it)add(it,mgPtr)}
 /* FINISHER's Import reference key (drawn by the page's chrome, with no touch of its own) */
 if(F.right&&F.name==='FINISHER'&&!F.hudFace)F.hits.push({x:26+1198-204,y:66,w:204,h:32,ns:1,fn:()=>post({t:'act',a:'IMPORT AUDIO'})})};

/* MANGLE: press and hold a room (Drive, Filter, Squash, Thump) and drag it along the chain. The
   rooms slide out of its way; letting go sets ORDER to that order, so the sound goes through the
   rooms as they stand. ORDER's names ("DRIVE › FILTER › …") say each order; a room a name leaves
   out keeps its place after the named ones. */
const MG_COL=['#b48e7f','#9eab81','#92a5b1','#c9895c'],MG_N=['DRIVE','FILTER','SQUASH','THUMP'],MG_HOLD=280;
const mgOrders=F=>{const j=F.ix.ORDER;return(F.P[j].o||[]).map(nm=>{const o=String(nm).toUpperCase().split('›').map(t=>MG_N.indexOf(t.trim())).filter(i=>i>=0);for(let i=0;i<4;i++)if(!o.includes(i))o.push(i);return o})};
const mgOrder=F=>{const os=mgOrders(F);return os[Math.round(F.n[F.ix.ORDER]*(os.length-1))]||[0,1,2,3]};
const mgLive=(F,m,cw)=>{const o=mgOrder(F).filter(s=>s!==m.s);o.splice(Math.max(0,Math.min(3,Math.floor((m.x-m.off+cw/2)/cw))),0,m.s);return o};
const mgPtr={down(F,x,y,w,h){const cw=(w-12)/4,X=x-6,pos=F.st.mgp||[0,1,2,3].map(s=>mgOrder(F).indexOf(s));let s=pos.findIndex(p=>X>=p*cw&&X<(p+1)*cw);if(s<0)return;
  F.st.mg={s,t0:performance.now(),x0:X,x:X,off:X-pos[s]*cw}},
 move(F,x,y,w,h){const m=F.st.mg;if(!m)return;m.x=x-6;if(performance.now()-m.t0<MG_HOLD&&Math.abs(m.x-m.x0)>10)F.st.mg=null},
 up(F,x,y,w,h){const m=F.st.mg;F.st.mg=null;if(!m||performance.now()-m.t0<MG_HOLD)return;const o=mgLive(F,m,(w-12)/4).join(),os=mgOrders(F),i=os.findIndex(q=>q.join()===o);
  if(i>=0){F.n[F.ix.ORDER]=os.length>1?i/(os.length-1):0;F.stale=true}}};
{const MF=FACES.find(f=>f.name==='MANGLE');if(MF){const d0=MF.draw0;MF.draw0=(g,w,h,F)=>{
 const st=F.st,cw=w/4,ord=F.ix.ORDER!=null?mgOrder(F):[0,1,2,3],m=st.mg,lift=!!m&&performance.now()-m.t0>=MG_HOLD,live=lift?mgLive(F,m,cw):ord,
  pos=st.mgp||(st.mgp=[0,1,2,3].map(s=>ord.indexOf(s)));let moving=false;
 for(let s=0;s<4;s++){if(lift&&s===m.s){pos[s]=(m.x-m.off)/cw;continue}const d=live.indexOf(s)-pos[s];if(Math.abs(d)>.003){pos[s]+=d*.3;moving=true}else pos[s]=live.indexOf(s)}
 if(!lift&&!moving&&ord.every((s,i)=>s===i)){d0(g,w,h,F);return}
 const tri=b=>[[b*cw-10,h/2-12],[b*cw+12,h/2],[b*cw-10,h/2+12]],wide=b=>[[b*cw-13,h/2-16],[b*cw+16,h/2],[b*cw-13,h/2+16]],path=q=>{g.moveTo(q[0][0],q[0][1]);g.lineTo(q[1][0],q[1][1]);g.lineTo(q[2][0],q[2][1]);g.closePath()};
 const room=(s,lifted)=>{const x=pos[s]*cw;g.save();
  if(lifted){const cx=x+cw/2;g.translate(cx,h/2);g.scale(1.04,1.04);g.translate(-cx,-h/2);g.save();g.shadowColor='rgba(0,0,0,.55)';g.shadowBlur=26;g.shadowOffsetY=10;g.fillStyle='#161514';g.fillRect(x+4,4,cw-8,h-8);g.restore()}
  g.beginPath();g.rect(x,0,cw,h);g.clip();g.translate(x-s*cw,0);
  /* the room's own halves of the arrows stay out: the arrows between the rooms are drawn on top */
  const own=[s,s+1].filter(b=>b>0&&b<4);g.save();g.beginPath();g.rect(s*cw+4,4,cw-8,h-8);g.clip();g.beginPath();own.forEach(b=>path(wide(b)));g.fillStyle=g.strokeStyle=M('#161514',MG_COL[s],.1);g.lineWidth=3;g.fill();g.stroke();g.restore();
  g.beginPath();g.rect(s*cw,0,cw,h);g.clip();g.beginPath();g.rect(s*cw,0,cw,h);own.forEach(b=>path(wide(b)));g.clip('evenodd');d0(g,w,h,F);g.restore()};
 for(let s=0;s<4;s++)if(!(lift&&s===m.s))room(s,false);
 for(let b=1;b<4;b++)pg(g,tri(b),'#fff');
 if(lift)room(m.s,true)}}}

/* ---- touch: the approved page's full-screen handlers, the canvas upright ---- */
let dr=null;const pts=new Map();let last={};
let hudPointer = null;
function frontHit(hits,point) {
 for(let i=(hits?.length||0)-1;i>=0;i--){
   const hit=hits[i];
   if(inr(point,hit.x,hit.y,hit.w,hit.h))return hit;
 }
}
/* the approved page hands its undo snapshot to the faces' own touch code (index.html: window.__snap=snap) */
window.__snap=F=>snap(F);
const xy=e=>{const r=cv.getBoundingClientRect();return[(e.clientX-r.left)/fs,(e.clientY-r.top)/fs]},inr=(p,x,y,w,h)=>p[0]>=x&&p[0]<=x+w&&p[1]>=y&&p[1]<=y+h,snap=F=>{F.hist.push(F.sp?fSave(F):[...F.n]);F.hist.length>50&&F.hist.shift()};
const slide=(F,q)=>{const n=cl((q[0]-1033)/98);if(dr.m==='wet')F.wet=n;else F.n[dr.m]=n};
const begin=()=>{if(!gesture++)post({t:'begin'})},end=()=>{if(stOK){try{paint(F,cv,ch,k)}catch(e){}}sendChanges();if(exTouch){exTouch=false;extrasNow(F)}if(gesture&&!--gesture)post({t:'end'})};
function down(e){if(!F || hudPointer !== null)return;const p=xy(e);F.stale=true;dirty=true;
 const q=[p[0]*SW/W,p[1]*SW/W],mu=F.menu;
 const hud = frontHit(F.hudHits,q);
 if (hud && pts.size) return;
 /* a pointer the system already let go of can't be captured: the press still works */
 try{cv.setPointerCapture(e.pointerId)}catch(_){}
 /* The approved spatial face has its own A/B drawing. Its hit goes to the same session bank as
    the native window bar, before a parameter gesture begins; the bank owns its undo step. */
 if(F.sp&&!F.hudFace&&!mu&&inr(q,776,14,96,50)){post({t:'compare'});return}
 begin();
 if(mu){hudPointer=e.pointerId;F.menu=null;const z=frontHit(mu.hit,q);if(z){snap(F);exTouch=!!EXT[F.name];z.fn();F.dirty=true}return}
 if(hud)hudPointer=e.pointerId;
 pts.set(e.pointerId,[e.clientX,e.clientY]);if(dr&&dr.pt&&dr.pt.ptr.pinch&&pts.size===2){const a=[...pts.values()];snap(F);dr.pn={d:Math.hypot(a[0][0]-a[1][0],a[0][1]-a[1][1]),st:{}};F.st.dr=null;return}
 const h=hud||frontHit(F.hits,q);if(!h)return;
 if(hud&&!h.ns)snap(F);
 /* a face control of the face's own (TIMEBOMB's SHAPE) edits what it draws; PATTERN only picks a factory line */
 if(EXT[F.name]&&h.j!=null&&!bound[F.P[h.j].l]&&F.P[h.j].l!=='PATTERN')exTouch=true;
 /* sent on the press itself: a hold control (PRISM EQ's Listen) must act while held */
 if(h.ptr){dr={pt:h};exTouch=!!EXT[F.name];h.ptr.down(F,q[0]-h.x,q[1]-h.y,h.w,h.h);sendChanges();return}
 if(h.fn){h.fn();if(!h.ns&&!h.keep)F.dirty=true;return}
 F.dirty=true;if(h.drag!=null){dr={sl:h,m:h.drag};held=h.drag==='wet'?-1:h.drag;slide(F,q);return}
 if(h.sd){dr={sd:h,p:q,n:[...F.n]};return}
 const r=F.P[h.j];if(r.k==='t')F.n[h.j]=+!(F.n[h.j]>.5);else if(r.k==='s'){const m=r.o.length,c=Math.round(F.n[h.j]*(m-1));F.hist.pop();if(m<3){snap(F);F.n[h.j]=+!c}else F.menu={x:h.x,y:h.y+h.h/2+24,w:h.w,cols:m>12?[0,1].map(z=>r.o.slice(z*Math.ceil(m/2),(z+1)*Math.ceil(m/2)).map((t,i)=>{const k=i+z*Math.ceil(m/2);return{t,on:k===c,fn:()=>F.n[h.j]=k/(m-1)}})):[r.o.map((t,i)=>({t,on:i===c,fn:()=>F.n[h.j]=i/(m-1)}))]}}
 else{const now=performance.now();if(last.j===h.j&&now-last.t<320)F.n[h.j]=r.d;last={j:h.j,t:now};held=h.j;dr={j:h.j,p,n:F.n[h.j]}}}
function move(e){if(!dr||!F||!pts.has(e.pointerId))return;const p=xy(e);
 if(dr.pt){pts.has(e.pointerId)&&pts.set(e.pointerId,[e.clientX,e.clientY]);if(dr.pn){if(pts.size===2){const a=[...pts.values()];dr.pt.ptr.pinch(F,Math.hypot(a[0][0]-a[1][0],a[0][1]-a[1][1])/dr.pn.d,dr.pn.st)}}else{const z=dr.pt;z.ptr.move(F,p[0]*SW/W-z.x,p[1]*SW/W-z.y,z.w,z.h)}}
 else if(dr.sl)slide(F,[p[0]*SW/W,0]);
 else if(dr.sd){const q=[p[0]*SW/W,p[1]*SW/W],z=dr.sd;z.sd(F,dr.n,q[0]-dr.p[0],q[1]-dr.p[1],z.w,z.h,{x:(dr.p[0]-z.x)/z.w,y:(dr.p[1]-z.y)/z.h})}
 else if(dr.s){const[a,b]=F.xy;if(a!=null)F.n[a]=cl(dr.n[a]+(p[0]-dr.p[0])/F.s.w);F.n[b]=cl(dr.n[b]-(p[1]-dr.p[1])/F.s.h)}
 else F.n[dr.j]=cl(dr.n+(dr.h?(p[0]-dr.p[0])/260:(dr.p[1]-p[1]+(p[0]-dr.p[0])*.4)/230));
 F.stale=true;dirty=true;sendChanges()}
function up(e){
 const onHUD = hudPointer === e.pointerId;
 if(!onHUD && !pts.has(e.pointerId))return;
 if(onHUD)hudPointer=null;
 pts.delete(e.pointerId);
 if(dr&&dr.pt&&F){
   if(!dr.pn){
     if(e.type==='pointercancel' && F.name==='PRISM EQ'){F.st.dr=null;dr.pt.ptr.cancel?.(F)}
     else {
       const p=xy(e),target=dr.pt;
       target.ptr.up(F,p[0]*SW/W-target.x,p[1]*SW/W-target.y,target.w,target.h);
     }
     F.stale=true;
     dirty=true;
   }
   if(pts.size){end();return}
 }
 dr=null;
 held=-1;
 end();
}
/* A face's context menu (PRISM EQ's band menu, F.ctx): right-click or Control-click with a pointer,
   or a two-finger tap on the screen (both fingers down within 0.3 s, lifted within 0.5 s, still). */
const tap2={ids:new Map(),t:0,q:null,moved:false,armed:false};
function ctxAt(q){if(!F||!F.ctx)return false;if(F.st)F.st.dr=null;F.menu=null;begin();const ok=F.ctx(F,q[0],q[1]);F.stale=true;dirty=true;end();return ok}
function ctxDown(e){if(!F||!F.ctx)return false;const p=xy(e),q=[p[0]*SW/W,p[1]*SW/W];
 if(e.pointerType!=='touch'&&(e.button===2||e.ctrlKey)){e.preventDefault();ctxAt(q);return true}
 if(e.pointerType==='touch'){const now=performance.now();if(!tap2.ids.size){tap2.t=now;tap2.q=q;tap2.moved=false;tap2.armed=false}
  tap2.ids.set(e.pointerId,[e.clientX,e.clientY]);tap2.armed=tap2.ids.size===2&&now-tap2.t<300}
 return false}
function ctxMove(e){const a=tap2.ids.get(e.pointerId);if(a&&Math.hypot(e.clientX-a[0],e.clientY-a[1])>12)tap2.moved=true}
function ctxUp(e){if(!tap2.ids.has(e.pointerId))return;tap2.ids.delete(e.pointerId);if(tap2.ids.size)return;
 if(e.type==='pointerup'&&tap2.armed&&!tap2.moved&&performance.now()-tap2.t<500)ctxAt(tap2.q);tap2.armed=false}
/* PRISM EQ: a mouse or trackpad pointer hovering over the graph (no button) previews a new band */
function hoverAt(e,gone){if(!F||!F.hover||e.pointerType==='touch'||(!gone&&e.buttons))return;const q=gone?[null,null]:xy(e).map(v=>v*SW/W);if(F.hover(F,q[0],q[1])){F.stale=true;dirty=true}}
function wheel(e){if(!F)return;const q=xy(e).map(v=>v*SW/W);
 /* PRISM EQ: Alt (Option) + wheel sets the range of the band under the pointer or the selected one */
 if (F.name==='PRISM EQ' && e.altKey && !F.menu && F.altWheel){begin();const ok=F.altWheel(F,q[0],q[1],e.deltaY);if(ok){F.stale=true;dirty=true;e.preventDefault()}end();if(ok)return}
 if (F.name==='PRISM EQ' && (F.menu || frontHit(F.hudHits,q)))return;
 const h=F.hits?.find(z=>z.ptr&&z.ptr.pinch&&(F.name!=='PRISM EQ'||inr(q,z.x,z.y,z.w,z.h)));if(h){begin();h.ptr.pinch(F,Math.exp(-e.deltaY*.002),{});F.stale=true;dirty=true;end();e.preventDefault()}}

/* ---- drawing ---- */
/* PRISM EQ: while the processor's own picture is fresh (prismLive, about 30 a second), nothing on the
   face reads the sound fed in between, so a feed alone would paint the same picture again (pixel for
   pixel). Those frames are skipped; the feed still runs, so the face falls back to it at once if the
   processor's picture stops. EQ Match (learns from the fed sound) and a spectral band the processor
   sends no movement for still repaint on every feed. */
function soundUnread(F){if(F.name!=='PRISM EQ'||!F.E||!F.live||performance.now()-F.live.at>=600)return false;const E=F.E,L=F.live;
 if(E.match)return false;const sm=L.sm&&L.sm.length;for(const b of E.bands)if(b.on&&b.dy&&b.sp&&!sm)return false;return true}
function frame(){requestAnimationFrame(frame);if(!F)return;
 if(fresh){fresh=false;S.upd(total/SR);if(tempo)S.b=S.t*tempo/60;F.gq=null;F.gr=null;if(F.st){F.st.tk=null;F.st.pk0=null}if(!soundUnread(F))dirty=true}
 if(!dirty)return;dirty=false;syncWired();try{paint(F,cv,ch,k)}catch(e){post({t:'error',m:F.name+': '+e.message})}sendChanges()}
addEventListener('DOMContentLoaded',()=>{cv=document.getElementById('fc');size();addEventListener('resize',size);
 cv.addEventListener('pointerdown',e=>{if(!ctxDown(e))down(e)});cv.addEventListener('pointermove',e=>{ctxMove(e);move(e);hoverAt(e)});cv.addEventListener('pointerleave',e=>hoverAt(e,true));cv.addEventListener('pointerup',e=>{up(e);ctxUp(e)});cv.addEventListener('pointercancel',e=>{up(e);ctxUp(e)});cv.addEventListener('contextmenu',e=>e.preventDefault());cv.addEventListener('wheel',wheel,{passive:false});
 requestAnimationFrame(frame);post({t:'ready'})});
})();

'use strict';
/* DAWBREAKER: runs one approved plug-in face inside a plug-in window (UI/PluginWebFace.swift).
   The approved files (dbface_engine, f1–f8, sp) load unchanged before this one; tools/pluginfaces
   checks they are byte for byte the approved set. This file only:
   - swaps the demo loop for the slot's real input (fed in from Swift at 32 kHz),
   - re-ranges each control to the plug-in's real parameter and keeps both in step,
   - handles touch exactly as the approved page's full-screen view does. */
(function(){
const post=m=>{try{window.webkit.messageHandlers.dbface.postMessage(m)}catch(e){}};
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
let F=null,cv=null,ch=document.createElement('canvas'),fs=1,k=1,dirty=true,fresh=false;
let sent=[];const bound={},scale={};let held=-1,gesture=0;
const inv=(p,v)=>p.k==='s'?v/Math.max(1,p.o.length-1):p.k==='t'?(v>=.5?1:0):p.lg?Math.log(Math.max(v,1e-9)/p.lo)/Math.log(p.hi/p.lo):(v-p.lo)/((p.hi-p.lo)||1);
function size(){const vw=innerWidth,vh=innerHeight;fs=Math.min(vw/W,vh/H);const d=Math.min(devicePixelRatio||1,3);cv.width=Math.round(W*fs*d);cv.height=Math.round(H*fs*d);cv.style.width=W*fs+'px';cv.style.height=H*fs+'px';cv.style.left=(vw-W*fs)/2+'px';cv.style.top=(vh-H*fs)/2+'px';k=cv.width/W;ch=document.createElement('canvas');if(F)F.stale=true;dirty=true}
/* a knob on a stepped parameter (DOWNSHIFT's FADE IN) reads the step's own name */
const show0=show;show=function(p,n){return p.nm?p.nm[Math.round(val(p,n))]:show0(p,n)};

/* ---- a face whose whole state is the plug-in's (PRISM EQ's bands and modes) ---- */
const EK=['phase','res','chr','an','ares','spd','arg','tlt','rng','piano','gq','ag','inv','solo'],KN=['ATTACK','RELEASE','SCALE','OUTPUT','PAN'];
let stOK=false,stSent='';
function stGet(){const E=F.E,o={bands:E.bands.map(b=>Object.assign({},b)),k:{}};for(const x of EK)o[x]=E[x]??null;for(const l of KN)if(F.ix[l]!=null)o.k[l]=F.g(l);return o}
function stSend(){if(!stOK||!F||!F.E)return;const o=stGet(),t=JSON.stringify(o);if(t===stSent)return;stSent=t;if(gesture)post({t:'state',e:o})}
let tempo=0,beat0=null;
function sendChanges(){if(!F)return;stSend();for(let j=0;j<F.P.length;j++){const n=F.n[j];if(n===sent[j])continue;sent[j]=n;const p=F.P[j];if(bound[p.l])post({t:'set',l:p.l,v:val(p,n)/(scale[p.l]||1)})}
  const w=F.wet;if(w!=null&&w!==sent.wet){sent.wet=w;post({t:'wet',v:w})}if(F.off!==sent.off){sent.off=F.off;post({t:'off',v:!!F.off})}}
window.__dbf={
 open(name,real){F=FACES.find(f=>f.name===name);if(!F){post({t:'error',m:'no face '+name});return}
  if(F.name==='BPM COUNTER')bpmFace(F);
  post({t:'params',p:F.P.map(p=>({k:p.k,l:p.l,lo:p.lo,hi:p.hi,n:p.o?p.o.length:null}))});},
 /* real: {label:{lo,hi,d,v,o,sc,lg}} for the labels the plug-in has */
 bind(real){for(const[l,r]of Object.entries(real)){const j=F.ix[l];if(j==null)continue;const p=F.P[j];bound[l]=1;scale[l]=r.sc||1;
   if(p.k==='k'){p.lo=r.lo*(r.sc||1);p.hi=r.hi*(r.sc||1);p.lg=!!(p.lg&&p.lo>0);if(r.o){p.nm=r.o;p.lg=false;p.u='int'}}
   else if(p.k==='s'&&r.o&&r.o.length!==p.o.length)p.o=r.o;
   p.d=Math.min(1,Math.max(0,inv(p,r.d*(r.sc||1))));F.n[j]=Math.min(1,Math.max(0,inv(p,r.v*(r.sc||1))));sent[j]=F.n[j]}
  F.stale=true;dirty=true;post({t:'bound',n:Object.keys(bound).length,of:F.P.length});},
 /* the plug-in's values now (preset, automation, undo); a control under the finger keeps its own */
 values(vs){for(const[l,v]of Object.entries(vs)){const j=F.ix[l];if(j==null||j===held)continue;const n=Math.min(1,Math.max(0,inv(F.P[j],v*(scale[l]||1))));if(Math.abs(n-F.n[j])>1e-6){F.n[j]=n;sent[j]=n;F.stale=true;dirty=true}}},
 slot(off,wet){if(F.off!==off){F.off=off;sent.off=off;F.stale=true;dirty=true}if(wet!=null&&F.wet!==wet){F.wet=wet;sent.wet=wet;F.stale=true;dirty=true}},
 /* PRISM EQ: the plug-in's bands, modes and output knobs (UI/PluginFaceSources.swift) */
 state(e){if(!F||!F.E)return;const E=F.E;if(e.bands)E.bands=e.bands.map(b=>Object.assign({},b));for(const x of EK)if(x in e)E[x]=e[x]==null?undefined:e[x];
  if(E.sel>=E.bands.length)E.sel=-1;E.multi=E.multi.filter(i=>i<E.bands.length);
  if(e.k)for(const[l,v]of Object.entries(e.k)){const j=F.ix[l];if(j!=null)F.n[j]=Math.min(1,Math.max(0,inv(F.P[j],v)))}
  F.ver++;if(F.st)F.st.cf=null;stOK=true;F.stale=true;dirty=true;paint(F,cv,ch,k);stSent=JSON.stringify(stGet())},
 /* the song's tempo: the faces' beat-timed drawing runs at it instead of the demo's */
 tempo(b){tempo=b>0?b:0},
 /* a MIDI FX has no sound: its face's clock runs on n silent sample pairs */
 idle(n){ingest(new Float32Array(2*n));fresh=true},
 feed(s){ingest(b64f(s));fresh=true},
 ingest(f32){ingest(f32);fresh=true}
};

/* ---- touch: the approved page's full-screen handlers, the canvas upright ---- */
let dr=null;const pts=new Map();let last={};
/* the approved page hands its undo snapshot to the faces' own touch code (index.html: window.__snap=snap) */
window.__snap=F=>snap(F);
/* PRISM EQ: one tap on the display adds a band (the design asks for two). The tap is handed to the
   face's own double-tap code, so the band lands exactly as the design places it; its hints say so. */
const ONE_TAP={'Double-tap to add a band':'Tap to add a band','Tap a band to edit it, or double-tap the display to add one':'Tap a band to edit it, or tap the display to add one'};
const fillText0=CanvasRenderingContext2D.prototype.fillText;
CanvasRenderingContext2D.prototype.fillText=function(t,...a){return fillText0.call(this,ONE_TAP[t]||t,...a)};
const oneTap=F=>{const k=F.st&&F.st.dr;if(F.name==='PRISM EQ'&&k&&k.la&&Math.hypot(k.la[2]-k.la[0],k.la[3]-k.la[1])<=8)F.st.lt={t:performance.now(),x:k.la[0],y:k.la[1]}};
const xy=e=>{const r=cv.getBoundingClientRect();return[(e.clientX-r.left)/fs,(e.clientY-r.top)/fs]},inr=(p,x,y,w,h)=>p[0]>=x&&p[0]<=x+w&&p[1]>=y&&p[1]<=y+h,snap=F=>{F.hist.push(F.sp?fSave(F):[...F.n]);F.hist.length>50&&F.hist.shift()};
const slide=(F,q)=>{const n=cl((q[0]-1033)/98);if(dr.m==='wet')F.wet=n;else F.n[dr.m]=n};
const begin=()=>{if(!gesture++)post({t:'begin'})},end=()=>{if(stOK){try{paint(F,cv,ch,k)}catch(e){}}sendChanges();if(gesture&&!--gesture)post({t:'end'})};
function down(e){if(!F)return;const p=xy(e);cv.setPointerCapture(e.pointerId);F.stale=true;dirty=true;begin();
 const q=[p[0]*SW/W,p[1]*SW/W],mu=F.menu;if(mu){F.menu=null;const z=mu.hit.find(z=>inr(q,z.x,z.y,z.w,z.h));if(z){snap(F);z.fn();F.dirty=true}return}
 pts.set(e.pointerId,[e.clientX,e.clientY]);if(dr&&dr.pt&&dr.pt.ptr.pinch&&pts.size===2){const a=[...pts.values()];snap(F);dr.pn={d:Math.hypot(a[0][0]-a[1][0],a[0][1]-a[1][1]),st:{}};F.st.dr=null;return}
 const h=[...F.hits].reverse().find(z=>inr(q,z.x,z.y,z.w,z.h));if(!h)return;if(!h.ns)snap(F);
 if(h.ptr){dr={pt:h};h.ptr.down(F,q[0]-h.x,q[1]-h.y,h.w,h.h);return}
 if(h.fn){h.fn();if(!h.ns&&!h.keep)F.dirty=true;return}
 F.dirty=true;if(h.drag!=null){dr={sl:h,m:h.drag};held=h.drag==='wet'?-1:h.drag;slide(F,q);return}
 if(h.sd){dr={sd:h,p:q,n:[...F.n]};return}
 const r=F.P[h.j];if(r.k==='t')F.n[h.j]=+!(F.n[h.j]>.5);else if(r.k==='s'){const m=r.o.length,c=Math.round(F.n[h.j]*(m-1));F.hist.pop();if(m<3){snap(F);F.n[h.j]=+!c}else F.menu={x:h.x,y:h.y+h.h/2+24,w:h.w,cols:m>12?[0,1].map(z=>r.o.slice(z*Math.ceil(m/2),(z+1)*Math.ceil(m/2)).map((t,i)=>{const k=i+z*Math.ceil(m/2);return{t,on:k===c,fn:()=>F.n[h.j]=k/(m-1)}})):[r.o.map((t,i)=>({t,on:i===c,fn:()=>F.n[h.j]=i/(m-1)}))]}}
 else{const now=performance.now();if(last.j===h.j&&now-last.t<320)F.n[h.j]=r.d;last={j:h.j,t:now};held=h.j;dr={j:h.j,p,n:F.n[h.j]}}}
function move(e){if(!dr||!F)return;const p=xy(e);
 if(dr.pt){pts.has(e.pointerId)&&pts.set(e.pointerId,[e.clientX,e.clientY]);if(dr.pn){if(pts.size===2){const a=[...pts.values()];dr.pt.ptr.pinch(F,Math.hypot(a[0][0]-a[1][0],a[0][1]-a[1][1])/dr.pn.d,dr.pn.st)}}else{const z=dr.pt;z.ptr.move(F,p[0]*SW/W-z.x,p[1]*SW/W-z.y,z.w,z.h)}}
 else if(dr.sl)slide(F,[p[0]*SW/W,0]);
 else if(dr.sd){const q=[p[0]*SW/W,p[1]*SW/W],z=dr.sd;z.sd(F,dr.n,q[0]-dr.p[0],q[1]-dr.p[1],z.w,z.h,{x:(dr.p[0]-z.x)/z.w,y:(dr.p[1]-z.y)/z.h})}
 else if(dr.s){const[a,b]=F.xy;if(a!=null)F.n[a]=cl(dr.n[a]+(p[0]-dr.p[0])/F.s.w);F.n[b]=cl(dr.n[b]-(p[1]-dr.p[1])/F.s.h)}
 else F.n[dr.j]=cl(dr.n+(dr.h?(p[0]-dr.p[0])/260:(dr.p[1]-p[1]+(p[0]-dr.p[0])*.4)/230));
 F.stale=true;dirty=true;sendChanges()}
function up(e){pts.delete(e.pointerId);if(dr&&dr.pt&&F){if(!dr.pn){const p=xy(e),z=dr.pt;oneTap(F);z.ptr.up(F,p[0]*SW/W-z.x,p[1]*SW/W-z.y,z.w,z.h);F.stale=true;dirty=true}if(pts.size){return}}
 dr=null;held=-1;end()}
function wheel(e){const h=F&&F.hits&&F.hits.find(z=>z.ptr&&z.ptr.pinch);if(h){begin();h.ptr.pinch(F,Math.exp(-e.deltaY*.002),{});F.stale=true;dirty=true;end();e.preventDefault()}}

/* ---- drawing ---- */
function frame(){requestAnimationFrame(frame);if(!F)return;
 if(fresh){fresh=false;S.upd(total/SR);if(tempo)S.b=S.t*tempo/60;F.gq=null;F.gr=null;if(F.st){F.st.tk=null;F.st.pk0=null}dirty=true}
 if(!dirty)return;dirty=false;try{paint(F,cv,ch,k)}catch(e){post({t:'error',m:F.name+': '+e.message})}sendChanges()}
addEventListener('DOMContentLoaded',()=>{cv=document.getElementById('fc');size();addEventListener('resize',size);
 cv.addEventListener('pointerdown',down);cv.addEventListener('pointermove',move);cv.addEventListener('pointerup',up);cv.addEventListener('pointercancel',up);cv.addEventListener('wheel',wheel,{passive:false});
 requestAnimationFrame(frame);post({t:'ready'})});
})();

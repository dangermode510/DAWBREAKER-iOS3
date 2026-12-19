'use strict';
/* DAWBREAKER: faces rebuilt after the approved set, for plug-ins whose controls changed since.
   Loads after the approved files (engine, f1–f8, sp) and before dbface_host.js; it only calls the
   approved page's own building blocks (sface, Sc, Pl, plot, WAVE …), so a rebuilt face is drawn,
   touched and kept in step with its plug-in exactly like the approved ones. tools/pluginfaces
   checks the approved files are unchanged and leaves the faces named in REBUILT out of the
   side-by-side with the approved page (they are new designs, not copies of it). */
// PRISM EQ: its graph-first layout (slim bottom bar, output and instances panels) replaced the approved one.
const REBUILT=['FORMANT','PRISM EQ'];

/* ---- FORMANT: vocal formant shifter. SHIFT and TILT on one XY pad ----
   Up = smaller voice (SHIFT +), down = bigger (SHIFT −); right = brighter (TILT +), left = warmer.
   Press anywhere on the pad and the dot jumps there and follows the finger; double-tap centres it.
   The envelope screen draws the live input's envelope and where FORMANT moves it, with the same
   law as the plug-in (Engine/Kit/FormantDSP.swift): SHIFT plus linked PITCH, TILT ±2.4 dB an octave
   from 1 kHz, never past ±12 dB. */
{
const FM_PAD='Shift and tilt',FM_M=24,FM_TAP=320;
/* SHIFT reads to the hundredth of a semitone, as the pad sets it */
const show0=show;show=function(p,n){if(p.fine){const v=val(p,n);return(v>0.004?'+':v<-0.004?'−':'')+Math.abs(v).toFixed(2)+' st'}return show0(p,n)};
const fmTilt=(F,hz)=>cl(F.g('TILT')/100*2.4*Math.log2(hz/1000),-12,12);
const fmEnv=(u,k)=>{let s=0,w=0;for(let d=-k;d<=k;d++){const q=1-Math.abs(d)/(k+1),x=cl(u+d/(NX-1));s+=xs(x)*q;w+=q}return s/w};
const fmArea=(F,w,h)=>{const it=F.items.find(i=>i.t==='s'&&i.title===FM_PAD),ty=it?it.ty:28;return{ty,W:w-12,H:h-ty-6}};
const fmSet=(F,x,y,w,h)=>{const a=fmArea(F,w,h),u=cl((x-6-FM_M)/(a.W-2*FM_M)),v=cl(1-(y-a.ty-FM_M)/(a.H-2*FM_M));F.n[F.ix.TILT]=u;F.n[F.ix.SHIFT]=v;F.stale=true};
const fmPtr={down(F,x,y,w,h){window.__snap&&window.__snap(F);const now=performance.now(),st=F.st;
  if(st.fmTap&&now-st.fmTap<FM_TAP){F.n[F.ix.TILT]=.5;F.n[F.ix.SHIFT]=.5;st.fmTap=0;st.fmDrag=0;F.stale=true;return}
  st.fmTap=now;st.fmDrag=1;fmSet(F,x,y,w,h)},
 move(F,x,y,w,h){if(F.st.fmDrag)fmSet(F,x,y,w,h)},
 up(F){F.st.fmDrag=0}};
/* the pad: a field of dots that swell and light round the dot, a soft cross at the centre */
const fmPad=(g,w,h,F)=>{const st=F.st,m=FM_M,pw=w-2*m,ph=h-2*m,u=F.n[F.ix.TILT],v=F.n[F.ix.SHIFT],px=m+u*pw,py=m+(1-v)*ph;
 /* the dot sits under the finger, 1:1, with nothing to catch up */
 const e={x:px,y:py};
 const lv=cl(S.rms*3.2),cols=Math.max(9,Math.round(pw/34)),rows=Math.max(7,Math.round(ph/34)),sx=pw/(cols-1),sy=ph/(rows-1),R=Math.max(sx,sy)*3.2;
 sg(g,m+pw/2,m,m+pw/2,m+ph,GRD,1);sg(g,m,m+ph/2,m+pw,m+ph/2,GRD,1);
 for(let i=0;i<cols;i++)for(let j=0;j<rows;j++){const x=m+i*sx,y=m+j*sy,d=Math.hypot(x-e.x,y-e.y)/R,f=Math.exp(-d*d*2.2);
  ci(g,x,y,1.3+f*(3.4+lv*2.2),f>.04?A(M('#8d96a3',F.a,cl(f*1.4)),.28+f*.72):'rgba(160,170,184,.26)')}
 T(g,'Smaller',m+pw/2,12,12,DIM,'center',600);T(g,'Bigger',m+pw/2,h-11,12,DIM,'center',600);
 g.save();g.translate(11,m+ph/2);g.rotate(-Math.PI/2);T(g,'Warmer',0,0,12,DIM,'center',600);g.restore();
 g.save();g.translate(w-11,m+ph/2);g.rotate(Math.PI/2);T(g,'Brighter',0,0,12,DIM,'center',600);g.restore();
 /* the dot: lit glass, a halo that breathes with the voice, a little lift while held */
 const lift=st.fmDrag?1:0,r=17+lift*2.5;
 ci(g,e.x,e.y,r*(2.1+lv*.9),gr(g,e.x,e.y,r*(2.1+lv*.9),A(F.a,.30+lift*.12),A(F.a,0)));
 g.save();g.shadowColor='rgba(0,0,0,.6)';g.shadowBlur=14+lift*8;g.shadowOffsetY=5+lift*4;ci(g,e.x,e.y,r,F.a);g.restore();
 ci(g,e.x,e.y,r,gr(g,e.x-r*.35,e.y-r*.45,r*1.5,'#ffffff',M(F.a,'#ffffff',.15),M(F.a,'#000000',.25)));
 ci(g,e.x,e.y,r-.5,null,'rgba(255,255,255,.55)',1);
 /* the numbers, in fixed slots */
 g.font=`600 12px ${SF}`;T(g,'Shift',m-4,m-12,12,DIM,'left');T(g,show(F.P[F.ix.SHIFT],v),m+34,m-12,13,INK,'left',700);
 T(g,'Tilt',w-m+4-58,m-12,12,DIM,'right');T(g,show(F.P[F.ix.TILT],u),w-m+4,m-12,13,INK,'right',700)};
/* the envelope: the voice's shape coming in (dashed) and going out (lit), F1–F3 marked where they land */
const fmEnvScreen=(g,w,h,F)=>plot(g,w,h,{l:34,b:20},(pw,ph)=>{aDb(g,pw,ph,0,-72,12);aHz(g,pw,ph);
 const du=(F.g('SHIFT')+(F.g('LINK')?F.g('PITCH'):0))/12/Math.log2(16000/30),lift=10,Y=d=>cl(-d/78,0,1.02)*ph,n=Math.max(1,Math.round(pw/4));
 const cache=F.st.fmc&&F.st.fmc.length===n+1?F.st.fmc:(F.st.fmc=new Float32Array(n+1));for(let i=0;i<=n;i++)cache[i]=fmEnv(i/n,10)+lift;
 const at=u=>{const x=cl(u)*n,i=Math.min(n-1,x|0);return mix(cache[i],cache[i+1],x-i)};
 const out=u=>at(u-du)+fmTilt(F,uHz(u));
 clip(g,pw,ph,()=>{pl(g,n,u=>[u*pw,Y(xs(u))],'rgba(255,255,255,.18)',1,ph,'rgba(255,255,255,.045)');
  g.setLineDash([6,4]);pl(g,n,u=>[u*pw,Y(at(u))],'rgba(255,255,255,.6)',1.4);g.setLineDash([]);
  pl(g,n,u=>[u*pw,Y(out(u))],null,0,ph,gv(g,0,ph,A(F.a,.42),A(F.a,.12),A(F.a,.02)));pl(g,n,u=>[u*pw,Y(out(u))],F.a,2.4);
  [[500,'F1'],[1500,'F2'],[2500,'F3']].forEach(([hz,l])=>{const u0=hzU(hz),u1=u0+du;if(u1<0||u1>1)return;const y0=Y(at(u0)),y1=Y(out(u1));
   sg(g,u0*pw,y0,u1*pw,y1,A(F.b,.7),1.2);ci(g,u0*pw,y0,3.5,'#fff');ci(g,u1*pw,y1,6.5,'#0a0d11',F.a,2);T(g,l,u1*pw,y1-15,12,INK,'center')})})});
sface('FORMANT','#bf91ff','#7fd6d0','Vocal formant and pitch shifter','SHIFT,-12,12,0,st;TILT,-100,100,0,%;DRIVE,0,100,0,%;MIX,0,100,100,%;OUTPUT,-12,12,0,dB;PITCH,-24,24,0,st;LINK?0;ROBOT?0',
 F=>C([1,R([1.25,Sc(FM_PAD,fmPad,{ptr:fmPtr})],[1,C([1.25,Sc('Vocal envelope',fmEnvScreen)],[1,Sc('Output',WAVE({sec:3}))])])],
      [150,R([2,Pl('Pitch',['PITCH','LINK','ROBOT'],{big:34})],[2,Pl('Formant',['SHIFT','TILT'],{big:34})],[1,Pl('Colour',['DRIVE'],{big:34})],[1.8,Pl('',['MIX','OUTPUT'],{big:34})])]),
 {idea:'Pitch and formant movement are independent. Link follows the pitched voice; Robot snaps a tracked note to the chromatic grid.'});
{const F=FACES.find(f=>f.name==='FORMANT');if(F)F.P[F.ix.SHIFT].fine=1}
}

/* SUPER SAMPLER: the existing main and filter pages remain intact. This comparison reads the
   slot's actual pre/post taps; a modeled filter curve cannot describe bit depth, jitter or drive. */
page('SUPER SAMPLER','Spectrum',F=>C([1,Sc('Input and output spectrum',(g,w,h,F)=>{
 const post=window.__dbf.postSpectrum(),at=u=>{const x=cl(u)*(post.length-1),i=x|0;return mix(post[i],post[Math.min(post.length-1,i+1)],x-i)};
 plot(g,w,h,{l:34,r:14,t:34,b:22},(pw,ph)=>{
  for(let i=0;i<=6;i++){const y=i*ph/6;sg(g,0,y,pw,y,GRD,1)}
  aHz(g,pw,ph);
  clip(g,pw,ph,()=>{
   const n=Math.max(128,Math.round(pw/3));
   g.setLineDash([6,4]);pl(g,n,u=>[u*pw,ph-S.at(u)*ph],'rgba(255,255,255,.72)',1.6);g.setLineDash([]);
   pl(g,n,u=>[u*pw,ph-at(u)*ph],F.a,2.5);
  });
  T(g,'Relative level',0,-18,11,DIM);
  sg(g,pw-240,-18,pw-218,-18,'rgba(255,255,255,.72)',1.6);T(g,'Input',pw-210,-18,12,INK);
  sg(g,pw-118,-18,pw-96,-18,F.a,2.5);T(g,'Output',pw-88,-18,12,INK);
 });
})]));

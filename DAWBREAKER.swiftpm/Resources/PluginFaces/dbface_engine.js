'use strict';
const TAU=Math.PI*2,W=1000,H=600,SR=32000,BPM=92,cl=(x,a=0,b=1)=>x<a?a:x>b?b:x,mix=(a,b,t)=>a+(b-a)*t;
const A=(hex,a)=>{const n=parseInt(hex.slice(1),16);return`rgba(${n>>16},${n>>8&255},${n&255},${cl(a)})`};
const M=(h1,h2,t)=>{const a=parseInt(h1.slice(1),16),b=parseInt(h2.slice(1),16),f=s=>Math.round(mix(a>>s&255,b>>s&255,t));return'#'+((1<<24)|(f(16)<<16)|(f(8)<<8)|f(0)).toString(16).slice(1)};
const PGS=['#8f3527','#b25a30','#c8973f','#94935a','#6b8577','#5c7380','#7d6d63'],PG=u=>{const x=cl(u)*6,i=Math.min(5,x|0);return M(PGS[i],PGS[i+1],x-i)};
const rnd=s=>{s=Math.sin(s*127.1+311.7)*43758.5453;return s-Math.floor(s)};
const db=x=>20*Math.log10(Math.max(x,1e-5)),lin=d=>Math.pow(10,d/20);
const hzU=f=>cl(Math.log(f/30)/Math.log(16000/30)),uHz=u=>30*Math.pow(16000/30,u);
/* the demo loop: four bars, made here, so every display has a real signal */
const spb=60/BPM,LEN=Math.round(SR*spb*16),BL=new Float32Array(LEN),BR=new Float32Array(LEN);
{const add=(i,l,r)=>{i%=LEN;BL[i]+=l;BR[i]+=r},at=b=>Math.round(b*spb*SR);let z=7;const N=()=>{z=(z*16807)%2147483647;return z/1073741823.5-1};
 for(let bar=0;bar<4;bar++)for(const b of[0,1.5,2.75]){const s=at(bar*4+b);for(let i=0;i<9000;i++){const t=i/SR,v=.85*Math.sin(TAU*(48*t+5.5*(1-Math.exp(-t*32))))*Math.exp(-t*9);add(s+i,v,v)}}
 for(let b=1;b<16;b+=2){const s=at(b);let p=0;for(let i=0;i<7000;i++){const t=i/SR,n=N();p+=.5*(n-p);const v=(.38*(n-p*.4)+.3*Math.sin(TAU*190*t))*Math.exp(-t*17);add(s+i,v*1.05,v*.95)}}
 for(let k=0;k<64;k++){const s=at(k/4+(k%2?.06:0)),o=k%8==6;let p=0;for(let i=0;i<(o?6500:1500);i++){const n=N(),h=n-p;p=n;const v=h*(k%2?.07:.13)*Math.exp(-i/SR*(o?14:60));add(s+i,v*.7,v*1.2)}}
 const roots=[41.2,49,36.71,55];for(let bar=0;bar<4;bar++){const f=roots[bar]*2;for(const b of[0,.75,1.5,2.5,3.25]){const s=at(bar*4+b);let lp=0;for(let i=0;i<11000;i++){const t=i/SR,x=2*((f*t)%1)-1;lp+=(.04+.12*Math.exp(-t*9))*(x-lp);add(s+i,lp*.34*Math.exp(-t*4),lp*.34*Math.exp(-t*4))}}
  [1,1.189,1.498,1.782].forEach((m,q)=>{const s=at(bar*4),n=at(4);for(let i=0;i<n;i++){const t=i/SR,e=Math.min(1,t*4)*Math.min(1,(n-i)/4000)*.05,g=f*4*m;add(s+i,e*Math.sin(TAU*g*t+.8*Math.sin(TAU*g*2*t)),e*Math.sin(TAU*g*1.004*t+q+.7*Math.sin(TAU*g*2*t)))}});
  [0,.5,1.25,1.75,2.5,3,3.5].forEach((b,q)=>{const g=f*8*[1,1.498,1.782,2,1.189,1.498,2.378][(q+bar)%7],s=at(bar*4+b);for(let i=0;i<9000;i++){const t=i/SR,v=.15*Math.exp(-t*8)*Math.sin(TAU*g*t+1.5*Math.exp(-t*12)*Math.sin(TAU*g*3*t)),pn=q%2?.75:.25;add(s+i,v*(1-pn)*1.4,v*pn*1.4)}})}
 let m=0;for(let i=0;i<LEN;i++)m=Math.max(m,Math.abs(BL[i]),Math.abs(BR[i]));for(let i=0;i<LEN;i++){BL[i]*=.9/m;BR[i]*=.9/m}}
const HOP=256,NH=Math.floor(LEN/HOP),Hmx=new Float32Array(NH),Hmn=new Float32Array(NH),Hpk=new Float32Array(NH),Hrms=new Float32Array(NH),Hb=[0,1,2,3].map(()=>new Float32Array(NH));
{const c=[120,700,4000].map(f=>1-Math.exp(-TAU*f/SR)),q=[0,0,0];for(let h=0;h<NH;h++){let a=-1,b=1,s=0,e=[0,0,0,0];for(let i=0;i<HOP;i++){const x=(BL[h*HOP+i]+BR[h*HOP+i])/2;a=Math.max(a,x);b=Math.min(b,x);s+=x*x;for(let k=0;k<3;k++)q[k]+=c[k]*(x-q[k]);[q[0],q[1]-q[0],q[2]-q[1],x-q[2]].forEach((v,k)=>e[k]=Math.max(e[k],Math.abs(v)))}Hmx[h]=a;Hmn[h]=b;Hpk[h]=Math.max(a,-b);Hrms[h]=Math.sqrt(s/HOP);for(let k=0;k<4;k++)Hb[k][h]=e[k]}}
const NF=2048,win=Float32Array.from({length:NF},(_,i)=>.5-.5*Math.cos(TAU*i/NF)),re=new Float32Array(NF),im=new Float32Array(NF),rv=new Uint16Array(NF);for(let i=0;i<NF;i++){let r=0;for(let b=0;b<11;b++)r|=(i>>b&1)<<(10-b);rv[i]=r}
function fft(){for(let n=2;n<=NF;n*=2){const a=-TAU/n,h=n/2;for(let k=0;k<h;k++){const c=Math.cos(a*k),s=Math.sin(a*k);for(let i=k;i<NF;i+=n){const j=i+h,x=re[j]*c-im[j]*s,y=re[j]*s+im[j]*c;re[j]=re[i]-x;im[j]=im[i]-y;re[i]+=x;im[i]+=y}}}}
const NS=128,S={t:0,b:0,f:0,h:0,sp:new Float32Array(NS),pkh:new Float32Array(NS),L:new Float32Array(1024),R:new Float32Array(1024),pk:0,rms:0,bd:[0,0,0,0],raf:0,
 H(n){return((this.h-n)%NH+NH)%NH},
 at(u){const x=cl(u)*(NS-1),i=x|0;return mix(this.sp[i],this.sp[Math.min(NS-1,i+1)],x-i)},
 upd(t){const dt=cl((t-this.real||.016),.001,.1);this.real=t;this.t=t;this.b=t/spb;const p=Math.floor(t*SR);this.f=p%LEN;this.h=Math.floor(this.f/HOP);
  for(let i=0;i<1024;i++){const j=(this.f+i+LEN-1024)%LEN;this.L[i]=BL[j];this.R[i]=BR[j]}
  for(let i=0;i<NF;i++){const j=(this.f-NF+i+LEN)%LEN;re[rv[i]]=(BL[j]+BR[j])*.5*win[i];im[rv[i]]=0}fft();
  const k=1-Math.exp(-dt*9);for(let b=0;b<NS;b++){const lo=uHz(b/NS)/SR*NF,hi=uHz((b+1)/NS)/SR*NF;let m=0;const a0=Math.floor(lo),a1=Math.max(a0+1,Math.ceil(hi));for(let i=a0;i<=a1&&i<NF/2;i++)m=Math.max(m,re[i]*re[i]+im[i]*im[i]);const d=10*Math.log10(m/(NF*NF/16)+1e-10)+(b/NS)*22,v=cl((d+66)/66);this.sp[b]=v>this.sp[b]?mix(this.sp[b],v,.7):mix(this.sp[b],v,k);this.pkh[b]=Math.max(this.sp[b],this.pkh[b]-dt*.16)}
  const e=1-Math.exp(-dt*10),h=this.H(0);this.pk=Math.max(Hpk[h],this.pk*(1-e));this.rms=mix(this.rms,Hrms[h],e);for(let q=0;q<4;q++)this.bd[q]=Math.max(Hb[q][h],this.bd[q]*(1-e))}};
/* gain reduction worked out over the loop from the face's own settings */
function grOf(F,id,src,thr,ratio,atk,rel,mode){const key=[thr,ratio,atk,rel,mode].join();F.gr=F.gr||{};const c=F.gr[id];if(c&&c.key===key)return c.d;const d=new Float32Array(NH),ka=1-Math.exp(-8/Math.max(atk,.5)),kr=1-Math.exp(-8/Math.max(rel,1));let g=0;
 for(let pass=0;pass<2;pass++)for(let i=0;i<NH;i++){const l=db(src[i]);let w=mode==='gate'?(l<thr?ratio:0):mode==='exp'?Math.min(ratio,Math.max(0,thr-l)*1.5):Math.max(0,l-thr)*(1-1/ratio);const k=mode?(w<g?ka:kr):(w>g?ka:kr);g+=(w-g)*k;d[i]=g}F.gr[id]={key,d};return d}
/* drawing helpers */
const pl=(g,n,fn,col,lw,base,fill)=>{g.beginPath();for(let i=0;i<=n;i++){const p=fn(i/n,i);i?g.lineTo(p[0],p[1]):g.moveTo(p[0],p[1])}if(col){g.strokeStyle=col;g.lineWidth=lw||2;g.lineJoin='round';g.stroke()}if(fill){const a=fn(1,n),b=fn(0,0);if(base!=null){g.lineTo(a[0],base);g.lineTo(b[0],base)}g.closePath();g.fillStyle=fill;g.fill()}};
const rr=(g,x,y,w,h,r,col,st,lw)=>{g.beginPath();g.roundRect(x,y,w,h,r);if(col){g.fillStyle=col;g.fill()}if(st){g.strokeStyle=st;g.lineWidth=lw||1;g.stroke()}};
const bx=(g,x,y,w,h,c)=>{g.fillStyle=c;g.fillRect(x,y,w,h)};
const ci=(g,x,y,r,col,st,lw)=>{g.beginPath();g.arc(x,y,Math.max(0,r),0,TAU);if(col){g.fillStyle=col;g.fill()}if(st){g.strokeStyle=st;g.lineWidth=lw||1;g.stroke()}};
const ar=(g,x,y,r,a,b,col,lw)=>{g.beginPath();g.arc(x,y,Math.max(0,r),a,b);g.strokeStyle=col;g.lineWidth=lw||2;g.stroke()};
const sg=(g,x1,y1,x2,y2,col,lw)=>{g.beginPath();g.moveTo(x1,y1);g.lineTo(x2,y2);g.strokeStyle=col;g.lineWidth=lw||1;g.stroke()};
const pg=(g,pts,col,st,lw)=>{g.beginPath();pts.forEach((p,i)=>i?g.lineTo(p[0],p[1]):g.moveTo(p[0],p[1]));g.closePath();if(col){g.fillStyle=col;g.fill()}if(st){g.strokeStyle=st;g.lineWidth=lw||1;g.stroke()}};
const LF='"Barlow Condensed"';
const tx=(g,s,x,y,z,col,al,f,wt)=>{g.font=`${wt||600} ${z}px ${f||LF}, sans-serif`;g.fillStyle=col;g.textAlign=al||'left';g.textBaseline='middle';g.fillText(s,x,y)};
const gv=(g,y0,y1,...c)=>{const q=g.createLinearGradient(0,y0,0,y1);c.forEach((k,i)=>q.addColorStop(i/(c.length-1),k));return q};
const gh=(g,x0,x1,...c)=>{const q=g.createLinearGradient(x0,0,x1,0);c.forEach((k,i)=>q.addColorStop(i/(c.length-1),k));return q};
const gr=(g,x,y,r,...c)=>{const q=g.createRadialGradient(x,y,0,x,y,Math.max(1,r));c.forEach((k,i)=>q.addColorStop(i/(c.length-1),k));return q};
const grid=(g,w,h,nx,ny,col)=>{g.strokeStyle=col;g.lineWidth=1;g.beginPath();for(let i=1;i<nx;i++){g.moveTo(w*i/nx,0);g.lineTo(w*i/nx,h)}for(let i=1;i<ny;i++){g.moveTo(0,h*i/ny);g.lineTo(w,h*i/ny)}g.stroke()};
const hzGrid=(g,w,h,col,tcol)=>{for(const f of[50,100,200,500,1000,2000,5000,10000]){const x=hzU(f)*w;sg(g,x,0,x,h,col);tx(g,f>=1000?f/1000+'k':f,x+4,h-10,14,tcol||col)}};
/* scrolling waveform: f(hop value)->value */
const wave=(g,x,y,w,h,col,fn,n)=>{n=n||Math.round(w/3);g.beginPath();for(let i=0;i<=n;i++){const k=S.H(n-i),a=fn?fn(Hmx[k],k):Hmx[k];g.lineTo(x+w*i/n,y-a*h)}for(let i=n;i>=0;i--){const k=S.H(n-i),a=fn?fn(Hmn[k],k):Hmn[k];g.lineTo(x+w*i/n,y-a*h)}g.closePath();g.fillStyle=col;g.fill()};
/* live scope, triggered on a rising zero */
const trig=()=>{for(let i=1;i<500;i++)if(S.L[i-1]<0&&S.L[i]>=0)return i;return 0};
const scope=(g,x,y,w,h,col,lw,fn,ch)=>{const o=trig(),B=ch?S.R:S.L;pl(g,256,(u,i)=>{const v=B[o+i*2];return[x+u*w,y-(fn?fn(v,u,i):v)*h]},col,lw)};
/* vectorscope points */
const goni=(g,x,y,r,col,wd,sz,half)=>{g.fillStyle=col;for(let i=0;i<1024;i+=2){const m=(S.L[i]+S.R[i])*.7,s=(S.L[i]-S.R[i])*.7*wd*2.2;let px=x-s*r,py=y-(half?Math.abs(m):m)*r;g.fillRect(px,py,sz||2.5,sz||2.5)}};
const corr=()=>{let a=0,b=0,c=0;for(let i=0;i<1024;i++){a+=S.L[i]*S.R[i];b+=S.L[i]**2;c+=S.R[i]**2}return a/Math.sqrt(b*c+1e-9)};
const spec=(g,w,h,col,lw,fill,fn,n)=>pl(g,n||160,u=>[u*w,h-(fn?fn(S.at(u),u):S.at(u))*h],col,lw,h,fill);
const needle=(g,x,y,r,v,ink,col,lab)=>{const a=-Math.PI*.8+v*Math.PI*.6;ar(g,x,y,r,-Math.PI*.8,-Math.PI*.2,ink,2);for(let i=0;i<=10;i++){const q=-Math.PI*.8+i/10*Math.PI*.6;sg(g,x+Math.cos(q)*r,y+Math.sin(q)*r,x+Math.cos(q)*(r+(i%5?8:15)),y+Math.sin(q)*(r+(i%5?8:15)),i>7?col:ink,2)}sg(g,x,y,x+Math.cos(a)*(r+6),y+Math.sin(a)*(r+6),col,3);ci(g,x,y,9,ink);if(lab)tx(g,lab,x,y-r*.45,17,ink,'center')};
/* parameters */
const KSC=[[0,2,4,5,7,9,11],[0,2,3,5,7,8,10],[0,2,3,5,7,8,11],[0,2,3,5,7,9,11],[0,2,3,5,7,9,10],[0,1,3,5,7,8,10],[0,2,4,6,7,9,11],[0,2,4,5,7,9,10],[0,1,3,5,6,8,10],[0,2,4,7,9],[0,3,5,7,10],[0,3,5,6,7,10],[0,1,2,3,4,5,6,7,8,9,10,11],[0,2,4,6,8,10],[0,2,3,5,6,8,9,11],[0,1,4,5,7,8,10],[0,2,3,6,7,8,11],[0,1,5,7,8]];
function parse(str){return str.split(';').map(s=>{s=s.trim();if(s.includes('=')){const[l,r]=s.split('='),[o,d]=r.split('@');const os=o.match(/\d+\/\d+[DT]?|[^\/]+/g);return{k:'s',l,o:os,d:(+d||0)/Math.max(1,os.length-1)}}if(s.includes('?')){const[l,d]=s.split('?');return{k:'t',l,d:+d||0}}const q=s.split(','),lo=+q[1],hi=+q[2],d=+q[3],lg=q[5]==='L';return{k:'k',l:q[0],lo,hi,u:q[4]||'',lg,d:lg?Math.log(d/lo)/Math.log(hi/lo):(d-lo)/(hi-lo)}})}
const val=(p,n)=>p.k==='s'?Math.round(n*(p.o.length-1)):p.k==='t'?+(n>.5):p.lg?p.lo*Math.pow(p.hi/p.lo,n):p.lo+(p.hi-p.lo)*n;
function show(p,n){const v=val(p,n);if(p.k==='s')return p.o[v];if(p.k==='t')return v?'On':'Off';const u=p.u;if(u==='Hz')return v>=1000?(v/1000).toFixed(v<10000?1:0)+' kHz':v.toFixed(v<20?1:0)+' Hz';if(u==='int')return''+Math.round(v);if(u==='st')return(v>0?'+':'')+Math.round(v)+' st';if(u===':1')return v.toFixed(1)+':1';if(u==='ms'&&v>=1000)return(v/1000).toFixed(1)+' s';const d=p.hi-p.lo>60?0:1;return(u==='dB'&&v>0&&p.lo<0?'+':'')+v.toFixed(d)+(u==='%'?'%':u?' '+u:'')}
/* knob styles, one set of gestures */
const KN={
 cap(g,x,y,r,n,F){const a=Math.PI*(.75+1.5*n);ar(g,x,y,r+6,Math.PI*.75,Math.PI*2.25,A(F.i,.22),3);ar(g,x,y,r+6,Math.PI*.75,a,F.a,3);ci(g,x+2,y+5,r,'rgba(0,0,0,.35)');ci(g,x,y,r,gv(g,y-r,y+r,'#e9ebee','#8c9198','#565b62'));ci(g,x,y,r*.8,gv(g,y-r,y+r,'#8c9198','#d3d6da'));sg(g,x+Math.cos(a)*r*.3,y+Math.sin(a)*r*.3,x+Math.cos(a)*r*.78,y+Math.sin(a)*r*.78,'#15171a',4)},
 bake(g,x,y,r,n,F){const a=Math.PI*(.75+1.5*n);for(let i=0;i<=10;i++){const q=Math.PI*(.75+.15*i);sg(g,x+Math.cos(q)*(r+3),y+Math.sin(q)*(r+3),x+Math.cos(q)*(r+9),y+Math.sin(q)*(r+9),A(F.i,.75),2)}ci(g,x+2,y+6,r,'rgba(0,0,0,.35)');g.beginPath();for(let i=0;i<=72;i++){const q=i/72*TAU+a,k=r*(i%6<3?1:.94);g.lineTo(x+Math.cos(q)*k,y+Math.sin(q)*k)}g.fillStyle=gv(g,y-r,y+r,'#3a3b3f','#121315');g.fill();ci(g,x,y,r*.66,gv(g,y-r,y+r,'#4b4d52','#1d1e21'));sg(g,x+Math.cos(a)*r*.2,y+Math.sin(a)*r*.2,x+Math.cos(a)*r*.95,y+Math.sin(a)*r*.95,'#fff',3)},
 ring(g,x,y,r,n,F){const a=Math.PI*(.75+1.5*n);g.lineCap='round';ar(g,x,y,r,Math.PI*.75,Math.PI*2.25,A(F.i,.18),8);ar(g,x,y,r,Math.PI*.75,a,F.a,8);g.lineCap='butt';ci(g,x+Math.cos(a)*r,y+Math.sin(a)*r,6,F.i)},
 chick(g,x,y,r,n,F){const a=Math.PI*(.75+1.5*n);for(let i=0;i<=10;i++){const q=Math.PI*(.75+.15*i);ci(g,x+Math.cos(q)*(r+7),y+Math.sin(q)*(r+7),2,F.i)}g.save();g.translate(x,y);g.rotate(a);ci(g,2,4,r*.75,'rgba(0,0,0,.3)');ci(g,0,0,r*.74,F.k||'#18181a');pg(g,[[-r*.8,-r*.26],[r*.5,-r*.28],[r*1.02,0],[r*.5,r*.28],[-r*.8,r*.26]],M(F.k||'#26262a','#ffffff',.12));sg(g,r*.25,0,r*.95,0,'#fff',3);g.restore()},
 led(g,x,y,r,n,F){for(let i=0;i<=14;i++){const q=Math.PI*(.75+1.5*i/14),on=i/14<=n+.001;ci(g,x+Math.cos(q)*(r+6),y+Math.sin(q)*(r+6),3,on?F.a:A(F.i,.17))}ci(g,x,y+4,r*.84,'rgba(0,0,0,.4)');ci(g,x,y,r*.82,gv(g,y-r,y+r,M(F.p,'#ffffff',.24),M(F.p,'#000000',.3)));const a=Math.PI*(.75+1.5*n);ci(g,x+Math.cos(a)*r*.58,y+Math.sin(a)*r*.58,4,F.a)},
 slab(g,x,y,r,n,F){const a=Math.PI*(.75+1.5*n);ci(g,x+2,y+6,r,'rgba(0,0,0,.28)');ci(g,x,y,r,F.k||F.a);ci(g,x,y,r*.98,null,A('#000000',.25),2);g.save();g.translate(x,y);g.rotate(a);rr(g,r*.1,-r*.12,r*.85,r*.24,3,F.k&&/^#([0-9]|b8)/.test(F.k)?'#f3ebdd':F.i);g.restore()},
 pie(g,x,y,r,n,F){ci(g,x,y,r,A(F.i,.13));g.beginPath();g.moveTo(x,y);g.arc(x,y,r,-Math.PI/2,-Math.PI/2+TAU*Math.max(.004,n));g.closePath();g.fillStyle=F.a;g.fill();ci(g,x,y,r*.4,F.p)},
 wire(g,x,y,r,n,F){const a=Math.PI*(.75+1.5*n);ci(g,x,y,r,null,F.i,2);sg(g,x,y,x+Math.cos(a)*r,y+Math.sin(a)*r,F.a,4);ci(g,x,y,4,F.i)}
};
function ctl(g,F,j,c){const p=F.P[j],n=F.n[j],x=c.x+c.w/2,f=LF;
 if(p.k==='t'){const on=n>.5,w=Math.min(c.w-8,92),h=Math.min(44,c.h-4),y=c.y+c.h/2-h/2;rr(g,x-w/2,y,w,h,F.sq?3:10,on?F.a:A(F.i,.1),on?null:A(F.i,.35),1.5);tx(g,p.l,x,y+h/2+1,p.l.length>8?13:15,on?F.ai:F.i,'center');return}
 if(p.k==='s'){const w=c.w-8,h=Math.min(44,c.h-22),y=c.y+c.h/2-h/2+9;tx(g,p.l,x,y-12,14,A(F.i,.85),'center');rr(g,x-w/2,y,w,h,F.sq?3:10,A(F.i,.12),A(F.i,.35),1.5);const t=show(p,n);g.font=`600 16px ${f}`;const z=Math.min(17,17*(w-8)/(g.measureText(t).width*17/16+1));tx(g,t,x,y+h/2+1,z,F.i,'center');const m=p.o.length;if(m<9)for(let i=0;i<m;i++)bx(g,x-w/2+8+(w-16)*i/m,y+h-5,(w-16)/m-2,2.5,i===Math.round(n*(m-1))?F.a:A(F.i,.2));return}
 const st=F.kn;
 if(st==='fader'&&c.h>=130){const y0=c.y+28,y1=c.y+c.h-28,y=mix(y1,y0,n);rr(g,x-4,y0,8,y1-y0,4,A('#000000',.5));rr(g,x-4,y,8,y1-y,4,F.a);rr(g,x-20,y-11+3,40,22,4,'rgba(0,0,0,.3)');rr(g,x-20,y-11,40,22,4,gv(g,y-11,y+11,M(F.p,'#ffffff',.6),M(F.p,'#ffffff',.2)));bx(g,x-18,y-1,36,2.5,'#111111');tx(g,p.l,x,c.y+10,Math.min(15,c.w/p.l.length*2),F.i,'center');tx(g,show(p,n),x,c.y+c.h-9,15,A(F.i,.85),'center');return}
 if(st==='num'){rr(g,c.x+3,c.y+3,c.w-6,c.h-6,F.sq?2:9,A(F.i,.07));bx(g,c.x+3,c.y+c.h-7,(c.w-6)*n,4,F.a);const z=cl((c.w-12)/show(p,n).length*1.7,15,30);tx(g,show(p,n),x,c.y+c.h*.4,z,F.i,'center',F.ft);tx(g,p.l,x,c.y+c.h*.76,13,A(F.i,.8),'center');return}
 if(st==='bar'||c.h<70){const h=Math.min(16,c.h*.3),y=c.y+c.h*.62;tx(g,p.l,c.x+6,c.y+c.h*.3,15,F.i);tx(g,show(p,n),c.x+c.w-6,c.y+c.h*.3,15,A(F.i,.85),'right');rr(g,c.x+6,y-h/2,c.w-12,h,F.sq?1:h/2,A(F.i,.15));rr(g,c.x+6,y-h/2,Math.max(h,(c.w-12)*n),h,F.sq?1:h/2,F.a);return}
 const r=Math.min(c.w*.31,(c.h-58)/2,F.big||50),y=c.y+(c.h-46)/2+2;(KN[st]||KN.cap)(g,x,y,r,n,F);const ly=y+r+20;g.font=`600 16px ${f}, sans-serif`;tx(g,p.l,x,ly,Math.min(16,16*(c.w-8)/g.measureText(p.l).width),F.i,'center');tx(g,show(p,n),x,ly+17,16,A(F.i,.85),'center')}
function cells(x,y,w,h,ids,cols){const out=[],n=ids.length;if(!n)return out;const rows=Math.ceil(n/cols);ids.forEach((j,k)=>{const r=Math.floor(k/cols),inr=r===rows-1?n-r*cols:cols,cw=Math.min(w/inr,w/cols*1.6),ox=(w-cw*inr)/2;out.push({j,x:x+ox+cw*(k%cols),y:y+h/rows*r,w:cw,h:h/rows})});return out}
function layout(F){const ids=F.P.map((_,j)=>j),n=ids.length,half=Math.ceil(n/2);let s,c;
 switch(F.sh){
 case'glass':{const two=n>9,h=two?206:118;s={x:0,y:52,w:1000,h:548};F.dock={x:16,y:586-h,w:968,h};c=cells(26,590-h,948,h-8,ids,two?half:n);F.vh=548-h-16;break}
 case'left':s={x:300,y:68,w:676,h:508};c=cells(18,66,270,512,ids,2);break;
 case'right':s={x:24,y:68,w:676,h:508};c=cells(712,66,270,512,ids,2);break;
 case'pedal':{const h=n>8?212:132;s={x:28,y:72+h,w:944,h:508-h};c=cells(28,64,944,h-2,ids,n>8?half:n);break}
 case'disc':s={x:250,y:70,w:500,h:500,o:1};c=[...cells(14,66,226,512,ids.slice(0,half),n>8?2:1),...cells(760,66,226,512,ids.slice(half),n>8?2:1)];break;
 case'twin':s={x:232,y:68,w:536,h:508};c=[...cells(14,66,208,512,ids.slice(0,half),n>8?2:1),...cells(778,66,208,512,ids.slice(half),n>8?2:1)];break;
 case'list':s={x:0,y:52,w:690,h:548};c=cells(704,62,280,528,ids,n>10?2:1);break;
 case'strip':{const h=n>9?132:70;s={x:0,y:60+h,w:1000,h:540-h};c=cells(16,56,968,h,ids,n>9?half:n);break}
 default:{const h=n>9?220:F.kn==='fader'?200:140;s={x:28,y:66,w:944,h:522-h};c=cells(28,592-h+2,944,h-8,ids,F.cols||(n>9?half:n))}}
 F.s=s;F.cells=c}
function plate(g,F){const p=F.p;bx(g,0,0,W,H,p);const seed=F.id+1;
 switch(F.tx){
 case'brush':for(let i=0;i<600;i++){bx(g,0,i,W,1,A(rnd(i+seed)>.5?'#ffffff':'#000000',rnd(i*3+seed)*.06))}bx(g,0,0,W,H,gh(g,0,W,A('#ffffff',0),A('#ffffff',.14),A('#ffffff',0)));break;
 case'hammer':for(let i=0;i<2600;i++){const x=rnd(i+seed)*W,y=rnd(i*2.3+seed)*H,r=2+rnd(i*5)*5;ci(g,x,y,r,A('#000000',.06));ci(g,x-1,y-1.5,r*.6,A('#ffffff',.05))}break;
 case'wood':bx(g,0,0,W,H,A('#000000',.05));for(let y=0;y<H;y+=3)pl(g,40,u=>[u*W,y+Math.sin(u*5+y*.013+seed)*9+Math.sin(u*17+y*.05)*2],A(rnd(y+seed)>.5?'#000000':'#ffffff',.04+rnd(y*2)*.06),2);break;
 case'carbon':for(let y=0;y<H;y+=8)for(let x=0;x<W;x+=8)bx(g,x,y,8,8,A((x/8+y/8)%4<2?'#ffffff':'#000000',.05));break;
 case'dots':for(let y=10;y<H;y+=16)for(let x=10;x<W;x+=16)ci(g,x,y,1.6,A(F.i,.14));break;
 case'grid':for(let x=0;x<W;x+=25)sg(g,x,0,x,H,A(F.i,x%100?.07:.16));for(let y=0;y<H;y+=25)sg(g,0,y,W,y,A(F.i,y%100?.07:.16));break;
 case'paint':for(let i=0;i<150;i++){const x=rnd(i+seed)*W,y=rnd(i*7+seed)*H;if(x<30||x>970||y<14||y>586)pg(g,[[x,y],[x+rnd(i)*16,y+3],[x+rnd(i*3)*12,y+rnd(i*2)*12]],'#8f8a82')}bx(g,0,0,W,H,gv(g,0,H,A('#ffffff',.1),A('#000000',.16)));break;
 case'hazard':for(let x=-40;x<W+40;x+=40){pg(g,[[x,H],[x+20,H],[x+32,H-12],[x+12,H-12]],F.a)}bx(g,0,0,W,H,gv(g,0,H,A('#ffffff',.06),A('#000000',.15)));break;
 case'felt':for(let i=0;i<4500;i++)bx(g,rnd(i+seed)*W,rnd(i*3.1+seed)*H,2,1,A(rnd(i)>.5?'#ffffff':'#000000',.07));break;
 case'sheen':bx(g,0,0,W,H,gv(g,0,H,A('#ffffff',.16),A('#ffffff',0),A('#000000',.22)));break;
 case'scan':for(let y=0;y<H;y+=4)bx(g,0,y,W,1,A('#000000',.14));break}
 if(F.scr)[[14,H/2-120],[986,H/2-120],[14,H-18],[986,H-18]].forEach(([x,y],i)=>{ci(g,x,y,8,'#b9bcc0','#44474b',1.5);const q=rnd(i+seed)*3;sg(g,x-Math.cos(q)*6,y-Math.sin(q)*6,x+Math.cos(q)*6,y+Math.sin(q)*6,'#44474b',2)})}
function chrome(F,c,k){const g=c.getContext('2d');g.setTransform(k,0,0,k,0,0);g.clearRect(0,0,W,H);plate(g,F);const s=F.s;
 g.save();g.globalCompositeOperation='destination-out';g.fillStyle='#000';g.beginPath();s.o?g.arc(s.x+s.w/2,s.y+s.h/2,s.w/2,0,TAU):g.roundRect(s.x,s.y,s.w,s.h,s.x?(F.sq?4:14):0);g.fill();g.restore();
 if(s.x){g.beginPath();s.o?g.arc(s.x+s.w/2,s.y+s.h/2,s.w/2,0,TAU):g.roundRect(s.x,s.y,s.w,s.h,F.sq?4:14);g.strokeStyle='rgba(0,0,0,.55)';g.lineWidth=5;g.stroke();g.strokeStyle='rgba(255,255,255,.1)';g.lineWidth=1;g.stroke()}
 if(F.dock){const d=F.dock;rr(g,d.x,d.y,d.w,d.h,16,A(F.p,.86),A(F.i,.22),1.5)}
 const ht=F.i;g.font=`${F.fw||700} 30px "${F.ft}"`;const nw=g.measureText(F.name).width,z=Math.min(30,30*330/nw);tx(g,F.name,24,33,z,ht,'left',`"${F.ft}"`,F.fw||700);
 rr(g,410,12,230,38,F.sq?3:19,A(ht,.1));tx(g,F.dirty?'Edited  ·  tap to reset':'Default',525,32,17,ht,'center');
 rr(g,660,12,84,38,F.sq?3:19,A(ht,.1));rr(g,F.ab?702:660,12,42,38,F.sq?3:19,A(ht,.22));tx(g,'A',681,32,18,ht,'center');tx(g,'B',723,32,18,ht,'center');
 rr(g,756,12,66,38,F.sq?3:19,A(ht,.1));tx(g,'Undo',789,32,17,ht,'center');
 if(!F.midi&&!F.hasMix&&F.cat!=='Metering'){tx(g,'Wet',840,32,16,ht);rr(g,878,28,62,7,4,A(ht,.2));rr(g,878,28,62,7,4,F.a)}
 ci(g,968,31,16,F.off?A(ht,.12):F.a);ar(g,968,32,7,-Math.PI*.3,Math.PI*1.3,F.off?ht:F.ai,2.2);sg(g,968,21,968,31,F.off?ht:F.ai,2.2);
 for(const q of F.cells)ctl(g,F,q.j,q)}
const FACES=[];
/* def: name, category, shell, texture, knob, font, colours [plate ink accent second screen], idea, params, draw, extra */
function face(name,cat,sh,tex,kn,ft,col,idea,ps,draw,ex){const P=parse(ps),[p,i,a,b,s]=col.split(' ');const lum=h=>{const n=parseInt(h.slice(1),16);return(.3*(n>>16)+.59*(n>>8&255)+.11*(n&255))/255};
 const F={id:FACES.length,name,cat,sh,tx:tex,kn,ft,p,i,a,b,sc:s,idea,P,draw,n:P.map(q=>q.d),hist:[],st:{},midi:cat==='MIDI FX',ai:lum(a)>.5?'#0b0b0d':'#ffffff',hasMix:P.some(q=>/MIX|DRY|WET/.test(q.l)),...ex};
 F.v=new Proxy({},{get:(_,k)=>val(P[k],F.n[k])});if(ex&&ex.pre)for(const[k,v]of Object.entries(ex.pre))F.n[k]=F.P[k].d=v;layout(F);FACES.push(F)}
function paint(F,c,ch,k){if(F.sp)return spaint(F,c,ch,k);if(F.stale||F.chk!==ch||ch.k!==k){if(ch.width!==c.width||ch.height!==c.height){ch.width=c.width;ch.height=c.height}chrome(F,ch,k);F.stale=false;F.chk=ch;ch.k=k}
 const g=c.getContext('2d'),s=F.s;g.setTransform(k,0,0,k,0,0);g.save();g.beginPath();g.rect(s.x,s.y,s.w,s.h);g.clip();bx(g,s.x,s.y,s.w,s.h,F.sc);g.translate(s.x,s.y);if(F.off)g.globalAlpha=.25;g.save();F.draw(g,s.w,F.vh||s.h,F);g.restore();g.restore();g.setTransform(1,0,0,1,0,0);g.drawImage(ch,0,0)}

/* PRISM EQ, complete: same features and gestures as the app's */
{const SHP=['Bell','Low shelf','High shelf','Low cut','High cut','Notch','Band pass','Tilt','Flat tilt','All pass'],SLP=[6,12,18,24,36,48,72,96,192],PLC=['ST','L','R','M','S'],PCOL=['#d39a5e','#8fbdd0','#a9c48d','#d27f78','#b3a5c9','#dcc57f','#86bfae','#cf8a6c','#8fa6d0','#c79ab8','#bfc79a','#9cc4d6'],pc=i=>PCOL[i%12],PHASE=['Zero latency','Natural','Linear'],RES=['Low','Medium','High','Max'],CHR=['Clean','Subtle','Warm'],RNG=[3,6,12,24,30,36],AM_=['Off','Pre','Post','Pre + post'],SPD=['Very slow','Slow','Medium','Fast','Very fast'],ARG=['60 dB','90 dB','120 dB'],TLT=['0','1.5','3','4.5','6'],SMO=['1/12','1/6','1/3','1 oct'],OTH=['Lead vocal','808 bus','Keys'],INS=['None','Input 1','Input 2','Kick','808 bus','Lead vocal'],hz=f=>f>=1000?(f/1000).toFixed(f<10000?2:1)+' kHz':f.toFixed(f<100?1:0)+' Hz',sd=v=>(v>0?'+':'')+v.toFixed(1);
const G_=s=>s<=2||s===7||s===8,CUT=s=>s===3||s===4;
const NEW_BAND_Q=.75;
const nb=(o)=>({used:1,on:1,sh:0,f:1000,g:0,q:.71,sl:24,pl:0,dy:0,rg:0,th:-30,ex:0,sp:0,rs:0,dn:50,at:50,re:50,tl:1,au:0,tf:0,tlo:20,thi:20000,...o});
const fresh=()=>({bands:[nb({sh:3,f:34,sl:24}),nb({f:118,g:3.2,q:1.1}),nb({f:330,g:-2,q:1.2,dy:1,rg:-9,th:-34}),nb({f:900,g:2.2,q:1.4,pl:4}),nb({f:2700,g:0,q:.6,dy:1,sp:1,rg:-12,th:-60}),nb({f:6000,g:1,q:.7,dy:1,sp:1,rs:1,rg:-14,th:-72,dn:45}),nb({sh:2,f:10500,g:3,q:.71})],sel:4,multi:[],phase:0,res:1,chr:0,an:3,ares:2,spd:3,arg:1,tlt:3,rng:12,piano:0,gq:0,ag:0,inv:0,sc:3,tool:0,frz:0,match:0,mref:0,msm:2,mrep:0,mln:0,inst:0,ov:[1,0,0]});
/* magnitude of one band, in dB */
const mag=(b,g,f,gq)=>{const w=f/b.f,Q=b.sh===0&&gq?b.q*(1+Math.abs(g)/12):b.q,w2=w*w,L=x=>10*Math.log10(x+1e-12),a=10**(g/40),sA=Math.sqrt(a);switch(b.sh){case 0:{const p=(1-w2)**2;return L((p+(a*w/Q)**2)/(p+(w/(a*Q))**2))}case 1:return 20*Math.log10(a)+L(((a-w2)**2+(sA*w/Q)**2)/((1-a*w2)**2+(sA*w/Q)**2));case 2:return 20*Math.log10(a)+L(((1-a*w2)**2+(sA*w/Q)**2)/((a-w2)**2+(sA*w/Q)**2));case 3:case 4:{const r=b.sh===3?1/w:w;if(b.sl===192)return r>1?-120:0;const n=b.sl/6;return -10*Math.log10(1+r**(2*n))+(n>1?20*Math.log10(Math.max(.2,b.q/.707))*Math.exp(-((Math.log2(w)*2.6)**2)):0)}case 5:return L((1-w2)**2/((1-w2)**2+(w/Q)**2)+1e-4);case 6:return L((w/Q)**2/((1-w2)**2+(w/Q)**2));case 7:return mag({...b,sh:2},2*g,f)-g;case 8:return g*Math.log2(w)/5;default:return 0}};
const sg_=(F,b)=>G_(b.sh)?b.g*F.g('SCALE')/100:b.g;
const N=300,us=Float32Array.from({length:N},(_,i)=>i/(N-1)),fr=Array.from(us,u=>uHz(u)),raw=i=>xs(us[i])-us[i]*20;
/* one display frame: levels, dynamics, spectral movement, totals */
/* the app's measured picture (UI/PrismFaceLive.swift), while it is fresh; without it (a page on its own) the face draws its own */
const liveOf=F=>F.live&&performance.now()-F.live.at<600?F.live:null;
function calc(F){const E=F.E,st=F.st,L=liveOf(F),ck=S.f+'/'+(L?L.n:0);if(st.cf===ck&&st.curveVersion===F.ver)return st;st.cf=ck;st.curveVersion=F.ver;st.L=L;xspec();const z=()=>new Float32Array(N);st.env=st.env||{};st.dm=st.dm||{};st.tot=z();st.live=z();st.mv=z();st.cur=[];st.smv=false;const A0=1-Math.exp(-16/F.g('ATTACK')),R0=1-Math.exp(-16/F.g('RELEASE'));
 const keyLv=L?i=>L.key&&L.key.length?L.key[i]:-120:i=>E.sc?raw(i)-(fr[i]>180?(Math.log2(fr[i]/180))*24:0)+4:-120,inL=L&&L.pre&&L.pre.length?i=>L.pre[i]:raw;
 /* the spectral stage measures one movement per frequency: each spectral band gets its share where bands overlap */
 const spW=L&&L.sm?E.bands.map(b=>b.on&&b.dy&&b.sp&&G_(b.sh)?Float32Array.from(fr,f=>{const r=b.rg||-.001;return cl(mag(b,r,f)/r)}):null):null,spS=spW&&Float32Array.from(fr,(_,i)=>spW.reduce((a,w)=>a+(w?w[i]:0),0));
 E.bands.forEach((b,q)=>{const g=sg_(F,b),c=Float32Array.from(fr,f=>mag(b,g,f,E.gq));st.cur[q]=c;st.dm[q]=st.dm[q]||0;if(!b.on){st.dm[q]=0;return}for(let i=0;i<N;i++){st.tot[i]+=c[i];st.live[i]+=c[i]}
  if(b.dy&&G_(b.sh)&&!b.sp){st.lv=st.lv||{};if(L){st.lv[q]=L.lv[b.s]??-120;st.dm[q]=L.dm[b.s]??0}else{let lv=-120;for(let i=0;i<N;i++){if(trig(b,fr[i]))lv=Math.max(lv,b.ex?keyLv(i):raw(i))}st.lv[q]=lv;const t=Math.sign(b.rg)*Math.min(Math.abs(b.rg),Math.max(0,lv-b.th)*.5),k=Math.abs(t)>Math.abs(st.dm[q])?A0:R0;st.dm[q]+=(t-st.dm[q])*k}const lc=Float32Array.from(fr,f=>mag(b,g+st.dm[q],f,E.gq));st.lc=st.lc||{};st.lc[q]=lc;for(let i=0;i<N;i++)st.live[i]+=lc[i]-c[i]}else st.dm[q]=0;
  if(b.dy&&G_(b.sh)&&b.sp&&spW){st.smv=true;const m=st['m'+q]=st['m'+q]||z(),w=spW[q];st.lv=st.lv||{};st.lv[q]=L.lv[b.s]??-120;for(let i=0;i<N;i++){m[i]=spS[i]>0?L.sm[i]*w[i]/spS[i]:0;st.mv[i]+=m[i];st.live[i]+=m[i]}}
  else if(b.dy&&G_(b.sh)&&b.sp){st.smv=true;const e=st.env[q]=st.env[q]||new Float32Array(N).fill(-120),m=st['m'+q]=st['m'+q]||z(),rg=b.rg||-.001;let top=-120;for(let i=0;i<N;i++){const l=(b.ex?keyLv(i):raw(i))+(b.tl?3*Math.log2(fr[i]/1000):0);e[i]+=(l-e[i])*(l>e[i]?A0:R0);if(Math.abs(Math.log2(fr[i]/b.f))<.7/Math.sqrt(b.q))top=Math.max(top,e[i])}st.lv=st.lv||{};st.lv[q]=top;const wd=Math.round(6+(1-b.dn/100)*22);for(let i=0;i<N;i++){const wt=cl(mag({...b,q:b.q},rg,fr[i])/rg);let t=0;if(b.rs){let s=0,n=0;for(let k=-wd;k<=wd;k++){if(Math.abs(k)<3)continue;const j=i+k;if(j>=0&&j<N){s+=10**(e[j]/10);n++}}const ref=10*Math.log10(s/n+1e-12);if(e[i]>b.th)t=-Math.min(Math.abs(rg),Math.max(0,e[i]-ref-(1+b.dn*.05))*1.2)}else t=Math.sign(rg)*Math.min(Math.abs(rg),Math.max(0,e[i]-b.th)*.5);m[i]=mix(m[i],t*wt,.5);st.mv[i]+=m[i];st.live[i]+=m[i]}}});
 if(E.bands.some(b=>b.sp&&b.dy&&b.on)===false)st.smv=false;let s=0;for(let i=0;i<N;i++)s+=cl(st.live[i],-30,30);st.auto=L?L.ag||0:mix(st.auto||0,E.ag?-s/N*.9:0,.15);st.gain=F.g('OUTPUT')+st.auto;
 const fall=[6,12,24,48,96][E.spd]/(L?30:60),sm=[6,3,1,0][E.ares],sw=(a,src)=>{for(let i=0;i<N;i++){let d=0;for(let k=-sm;k<=sm;k++)d+=src(cl(i+k,0,N-1));d/=2*sm+1;a[i]=d>a[i]?mix(a[i],d,.6):Math.max(d,a[i]-fall)}};st.pre=st.pre||new Float32Array(N).fill(-120);st.post=st.post||new Float32Array(N).fill(-120);if(!E.frz&&(!L||st.ln!==L.n)){st.ln=L?L.n:0;sw(st.pre,inL);sw(st.post,L&&L.post&&L.post.length?i=>L.post[i]:i=>raw(i)+st.live[i]+st.gain)}
 const rf=i=>-46-us[i]*16+7*Math.exp(-((us[i]-.2)**2)*30)+5*Math.exp(-((us[i]-.65)**2)*40);if(E.match){st.ma=st.ma||Float32Array.from({length:N},(_,i)=>raw(i));if(E.mln){st.mf=(st.mf||0)+1;for(let i=0;i<N;i++)st.ma[i]=mix(st.ma[i],raw(i),.03)}if(st.mf){const w=[3,6,12,33][E.msm];st.mt=Float32Array.from({length:N},(_,i)=>{let d=0,n=0;for(let k=-w;k<=w;k+=Math.ceil(w/4)){const j=cl(i+k,0,N-1);d+=rf(j)-E.mref*3*Math.sin(us[j]*7)-st.ma[j];n++}return cl(d/n*F.g('AMOUNT')/100,-18,18)});let m=0;for(const v of st.mt)m+=v/N;for(let i=0;i<N;i++)st.mt[i]-=m}}else st.mt=null;return st}
const geo=(F,w,h)=>{const l=36,r=36,ph=h-18-(F.E.piano?30:0),pw=w-l-r,R_=F.E.rng;return{l,pw,ph,x:f=>l+hzU(f)*pw,f:x=>uHz((x-l)/pw),y:d=>ph/2-d/R_*(ph/2-8),d:y=>(ph/2-y)/(ph/2-8)*R_,sy:d=>cl((6-d)/(6-[-60,-90,-120][F.E.arg]),0,1.04)*ph}};
const npt=(F,b,G)=>[G.x(b.f),G.y(G_(b.sh)?sg_(F,b):0)],snapN=f=>440*2**(Math.round(12*Math.log2(f/440))/12),nn=f=>{const m=Math.round(69+12*Math.log2(f/440));return NN[((m%12)+12)%12]+(Math.floor(m/12)-1)};
const peaks=(F,G)=>{const a=F.st.post,lift=F.st.L?0:20,c=[];for(let i=6;i<N-6;i++){let p=1;for(let k=1;k<6;k++)if(a[i]<a[i-k]||a[i]<a[i+k])p=0;if(p)c.push([a[i]+us[i]*lift,i])}return c.sort((x,y)=>y[0]-x[0]).slice(0,9).map(q=>q[1])};
const tl=(F,i)=>Math.log2(fr[i]/1000)*[0,1.5,3,4.5,6][F.E.tlt];
function DISP(g,w,h,F){const E=F.E,s=calc(F),G=geo(F,w,h),R_=E.rng;F.lastG=G;
 g.save();g.translate(G.l,0);aHz(g,G.pw,G.ph);g.restore();for(let k=-3;k<=3;k++){const d=k*R_/3,y=G.y(d);sg(g,G.l,y,G.l+G.pw,y,k?GRD:GR2);T(g,d>0?'+'+d:d,G.l+G.pw+5,y,11.5,SA,'left',500)}const fl=[-60,-90,-120][E.arg];for(let d=0;d>=fl;d-=E.arg>1?20:10)T(g,d,G.l-5,G.sy(d),11,DIM,'right',500);
 g.save();g.beginPath();g.rect(G.l,0,G.pw,G.ph);g.clip();const P=(a,c,lw,fill)=>pl(g,N-1,(u,i)=>[G.l+us[i]*G.pw,G.sy(a[i]+tl(F,i))],c,lw,G.ph,fill);


 /* the analyzer: pre (soft white) and post (accent) spectra, and the sidechain key when an Ext band listens to it */
 if(E.an===1||E.an===3)P(s.pre,'rgba(255,255,255,.25)',1,'rgba(255,255,255,.07)');if(E.an>=2)P(s.post,A(F.a,.8),1.2,gv(g,0,G.ph,A(F.a,.42),A(F.a,.04)));if(E.an&&E.bands.some(b=>b.dy&&b.ex)&&(s.L?s.L.key:E.sc)){const K=s.L?i=>s.L.key[i]:i=>raw(i)-(fr[i]>180?Math.log2(fr[i]/180)*24:0)+4;pl(g,N-1,(u,i)=>[G.l+us[i]*G.pw,G.sy(K(i)+tl(F,i))],A('#e0894f',.85),1.3)}
 if(E.solo!=null&&E.bands[E.solo]){const b=E.bands[E.solo],o=.7/Math.sqrt(b.q),fe=b.dy&&b.tf&&G_(b.sh),a=G.x(fe?b.tlo:Math.max(30,b.f*2**-o)),c=G.x(fe?b.thi:Math.min(16000,b.f*2**o));bx(g,G.l,0,a-G.l,G.ph,'rgba(0,0,0,.72)');bx(g,c,0,G.l+G.pw-c,G.ph,'rgba(0,0,0,.72)')}
 const CV=(a,c,lw,ds,fill)=>{g.setLineDash(ds||[]);pl(g,N-1,(u,i)=>[G.l+us[i]*G.pw,G.y(cl(a[i],-R_*2,R_*2))],c,lw,G.y(0),fill);g.setLineDash([])};
 E.bands.forEach((b,q)=>{if(!b.on)return;const sel=E.sel===q||E.multi.includes(q);if(b.dy&&G_(b.sh)){const gg=sg_(F,b),lim=Float32Array.from(fr,f=>mag(b,gg+b.rg,f,E.gq));g.beginPath();for(let i=0;i<N;i++)g.lineTo(G.l+us[i]*G.pw,G.y(s.cur[q][i]));for(let i=N-1;i>=0;i--)g.lineTo(G.l+us[i]*G.pw,G.y(lim[i]));g.closePath();g.fillStyle=A(pc(q),sel?.16:.07);g.fill()}CV(s.cur[q],A(pc(q),sel?.95:.5),sel?1.7:1,b.pl?[6,4]:null,E.sel===q?A(pc(q),.16):null);if(b.dy&&G_(b.sh)&&!b.sp&&s.lc&&s.lc[q])CV(s.lc[q],A(pc(q),.95),1.6);if(b.dy&&b.sp&&G_(b.sh)&&s['m'+q]){const m=s['m'+q];g.beginPath();for(let i=0;i<N;i++)g.lineTo(G.l+us[i]*G.pw,G.y(s.cur[q][i]+m[i]));for(let i=N-1;i>=0;i--)g.lineTo(G.l+us[i]*G.pw,G.y(s.cur[q][i]));g.closePath();g.fillStyle=A(pc(q),.5);g.fill()}});
 if(E.mt||s.mt)CV(s.mt,A(SA,.95),1.7,[7,5]);const anyL=s.smv||E.bands.some(b=>b.on&&b.dy&&G_(b.sh));if(E.bands.length){CV(s.tot,`rgba(255,255,255,${anyL?.4:.95})`,anyL?1.3:2.3);if(anyL)CV(s.live,'#fff',2.2)}g.restore();
 drawPreview(g,F,G);
 if(E.tool===2)peaks(F,G).forEach(i=>{const x=G.l+us[i]*G.pw,y=G.sy(s.post[i]+tl(F,i));pg(g,[[x,y-3],[x-7,y-15],[x+7,y-15]],SA);T(g,nn(fr[i]),x,y-24,11.5,SA,'center')});
 E.bands.forEach((b,q)=>{const[x,y]=npt(F,b,G),sel=E.sel===q||E.multi.includes(q),r=sel?13:11,c=pc(q);if(x<G.l-4||x>G.l+G.pw+4)return;if(b.dy&&G_(b.sh)&&b.on){const y2=G.y(sg_(F,b)+b.rg);sg(g,x-9,y2,x+9,y2,A(c,.9),2);if(!b.sp){g.lineCap='round';sg(g,x,y,x,G.y(sg_(F,b)+s.dm[q]),c,5);g.lineCap='butt'}}ci(g,x,y,r,b.on?c:'#4a4e54',sel?'#fff':'rgba(0,0,0,.6)',sel?2:1);T(g,q+1,x,y+.5,12,'#0b0d10','center',700);if(b.pl)T(g,PLC[b.pl],x+r+4,y-r,11.5,c);if(b.dy&&G_(b.sh))T(g,b.sp?(b.rs?'Res':'Spec'):'Dyn',x,y+r+9,10.5,c,'center');if(E.piano&&E.sel===q)T(g,nn(b.f),x,y-r-9,12,SA,'center');if(E.solo===q)T(g,'Solo',x,y-r-9,12,SA,'center')});graphHandles(g,F,G);
 if(!E.bands.length){T(g,['Double-tap to add a band','Draw a curve to make bands','Drag a marked peak to make a band'][E.tool],w/2,G.ph/2-30,17,INK,'center');T(g,'Drag a node to move it, drag empty space to select several, pinch for Q',w/2,G.ph/2-8,13,DIM,'center')}else if(E.tool)T(g,['','Sketch: draw a curve','Grab: drag a marked peak'][E.tool],G.l+10,14,12.5,SA);
 if(E.frz)T(g,'Frozen',G.l+G.pw-8,14,12.5,SA,'right');const k=s.dr;if(k&&k.sk&&k.sk.length>1)pl(g,k.sk.length-1,(u,i)=>k.sk[i],SA,2.4);if(k&&k.la){const[x0,y0,x1,y1]=k.la;rr(g,Math.min(x0,x1),Math.min(y0,y1),Math.abs(x1-x0),Math.abs(y1-y0),3,'rgba(255,255,255,.06)');g.setLineDash([5,4]);rr(g,Math.min(x0,x1),Math.min(y0,y1),Math.abs(x1-x0),Math.abs(y1-y0),3,null,'rgba(255,255,255,.7)',1);g.setLineDash([])}
 if(E.piano){const y=h-28,sel=E.bands[E.sel],sm=sel?Math.round(69+12*Math.log2(sel.f/440)):-1,X=m=>G.x(440*2**((m-69)/12));for(let m=23;m<120;m++)if(![1,3,6,8,10].includes(m%12)){const a=Math.max(G.l,X(m-.6)),c=Math.min(G.l+G.pw,X(m+.6));if(c>a)rr(g,a,y,c-a-1,26,[0,0,2,2],m===sm?pc(E.sel):'#d9dce0');if(m%12===0&&X(m)>G.l+8&&X(m)<G.l+G.pw)T(g,'C'+(m/12-1),X(m),y+20,9,'#14171b','center')}for(let m=23;m<120;m++)if([1,3,6,8,10].includes(m%12)){const a=X(m-.42),c=X(m+.42);if(a>G.l&&c<G.l+G.pw)rr(g,a,y,c-a,15,[0,0,2,2],m===sm?pc(E.sel):'#14171b')}}

 if(s.msg&&S.real-s.msgT<1.8){rr(g,w/2-130,G.ph-40,260,30,9,'rgba(0,0,0,.8)','rgba(255,255,255,.2)');T(g,s.msg,w/2,G.ph-24.5,13,INK,'center')}
 drawBandHUD(g,F,G,w);
 drawOutputPanel(g,F,G,w);
 drawInstances(g,F,G,w);
}
const say=(F,t)=>{F.st.msg=t;F.st.msgT=S.real};
const trig=(b,f)=>b.tf?f>=b.tlo&&f<=b.thi:Math.abs(Math.log2(f/b.f))<.7/Math.sqrt(b.q);
const hit=(F,x,y,G)=>{let b=-1,bd=26;F.E.bands.forEach((q,i)=>{const p=npt(F,q,G),d=Math.hypot(p[0]-x,p[1]-y);if(d<bd){bd=d;b=i}});return b},add=(F,o)=>{if(F.E.bands.length>=24){say(F,'All 24 bands are in use');return -1}F.E.bands.push(nb({...o,q:NEW_BAND_Q}));F.E.sel=F.E.bands.length-1;F.E.multi=[];F.ver++;return F.E.sel};
/* fit bells to a drawn or learned curve */
const fit=(tg,max)=>{const r=Float32Array.from(tg),out=[];for(let k=0;k<max;k++){let m=0,mi=0;for(let i=0;i<N;i++)if(Math.abs(r[i])>m){m=Math.abs(r[i]);mi=i}if(m<.6)break;const g=r[mi];let a=mi,c=mi;while(a>0&&r[a]*g>0&&Math.abs(r[a])>m/2)a--;while(c<N-1&&r[c]*g>0&&Math.abs(r[c])>m/2)c++;const oc=Math.max(.15,(c-a)/N*9.06),b=nb({f:fr[mi],g:cl(g,-36,36),q:cl(1.4/oc,.2,12)});out.push(b);for(let i=0;i<N;i++)r[i]-=mag(b,b.g,fr[i])}return out};
const ptr={down(F,x,y,w,h){x-=6;y-=6;const E=F.E,G=geo(F,w-12,h-12),s=F.st;if(E.tool===1){s.dr={sk:[[x,y]],x,y};return}{const hd=handleAt(F,x,y,G);if(hd){__snap(F);s.dr=hd;dragHandle(F,hd,x,y,G);return}}let i=hit(F,x,y,G);if(i<0&&E.tool===0){const c=curveAt(F,G,x);if(c!=null&&Math.abs(y-G.y(c))<9&&E.bands.length<24){__snap(F);const was=E.sel,f=G.f(x),j=add(F,{f,g:0,sh:newShape(f)});s.dr={i:j,x,y,o:E.bands.map(b=>({...b})),rel:1,cv:1,was};return}const a=areaHit(F,x,y,G);if(a>=0){__snap(F);if(!E.multi.includes(a)){E.sel=a;E.multi=[]}F.ver++;s.dr={i:a,x,y,o:E.bands.map(b=>({...b})),rel:1};return}}if(i<0&&E.tool===2){const p=peaks(F,G).find(k=>Math.abs(G.l+us[k]*G.pw-x)<26);if(p!=null){__snap(F);i=add(F,{f:fr[p],g:0})}}if(i<0){s.dr={la:[x,y,x,y],x,y};return}__snap(F);if(!E.multi.includes(i)){E.sel=i;E.multi=[];F.ver++}s.dr={i,x,y,o:E.bands.map(b=>({...b}))}},
 move(F,x,y,w,h){x-=6;y-=6;const E=F.E,s=F.st,k=s.dr,G=geo(F,w-12,h-12);if(!k||k.no)return;if(k.hd){dragHandle(F,k,x,y,G);return}if(k.sk){k.sk.push([x,y]);return}if(k.la){k.la[2]=x;k.la[3]=y;return}if(Math.hypot(x-k.x,y-k.y)<(k.cv&&!k.mv?4:1))return;k.mv=1;F.dirty=true;const o=k.o[k.i],sc=Math.max(.01,F.g('SCALE')/100),ids=E.multi.includes(k.i)?E.multi:[k.i];let nf=k.rel?o.f*G.f(x)/G.f(k.x):G.f(x);if(E.piano)nf=snapN(nf);const oc=nf/o.f,dg=G_(o.sh)&&!k.rel?G.d(y)/sc-o.g:(G.d(y)-G.d(k.y))/sc,qf=2**(-(y-k.y)/70),ng=o.g+dg,scale=ids.length>1&&G_(o.sh)&&Math.abs(o.g)>.5;for(const i of ids){const b=E.bands[i],p=k.o[i];b.f=cl(i===k.i?nf:p.f*oc,10,30000);if(G_(b.sh))b.g=cl(scale?p.g*ng/o.g:p.g+dg,-36,36);else b.q=cl(p.q*qf,.1,40)}F.ver++},
 up(F,x,y,w,h){x-=6;y-=6;const E=F.E,s=F.st,k=s.dr,G=geo(F,w-12,h-12);s.dr=null;if(!k||k.no)return;if(k.hd){dragHandle(F,k,x,y,G);endHandle(F,k);return}if(k.sk&&k.sk.length>6){__snap(F);const t=new Float32Array(N),p=k.sk.slice().sort((a,b)=>a[0]-b[0]);for(let i=0;i<N;i++){const X_=G.l+us[i]*G.pw;if(X_<p[0][0]||X_>p[p.length-1][0])continue;let j=p.findIndex(z=>z[0]>=X_);j=Math.max(0,j);t[i]=G.d(p[j][1])}const f=fit(t,Math.min(8,24-E.bands.length));f.forEach(b=>E.bands.push(b));E.sel=E.bands.length-1;F.ver++;F.dirty=true;say(F,f.length+' bands from your sketch');return}if(k.la&&Math.hypot(k.la[2]-k.la[0],k.la[3]-k.la[1])>8){const[a,b,c,d]=k.la,ins=E.bands.map((q,i)=>i).filter(i=>{const p=npt(F,E.bands[i],G);return p[0]>Math.min(a,c)&&p[0]<Math.max(a,c)&&p[1]>Math.min(b,d)&&p[1]<Math.max(b,d)});E.multi=ins.length>1?ins:[];E.sel=ins.length?ins[0]:-1;F.ver++;return}if(k.mv)return;if(k.cv){E.bands.splice(k.i,1);E.sel=k.was;E.multi=[];F.ver++}const now=performance.now(),i=hit(F,x,y,G);if(s.lt&&now-s.lt.t<350&&Math.hypot(s.lt.x-x,s.lt.y-y)<30){s.lt=null;__snap(F);if(i>=0)E.bands[i].on=+!E.bands[i].on;else{let f=G.f(x);if(E.piano)f=snapN(f);add(F,{f,g:cl(G.d(y)/Math.max(.01,F.g('SCALE')/100),-36,36)})}F.dirty=true;F.ver++;return}s.lt={t:now,x,y};if(i<0&&E.tool!==1&&!(k.rel&&!k.cv)){E.sel=-1;E.multi=[];F.ver++}},
 pinch(F,r,st){const b=F.E.bands[F.E.sel];if(!b)return;b.q=cl((st.q=st.q||b.q)*r,.1,40);F.ver++;F.dirty=true}};
/* small glass controls */
const tk=(g,F,x,y,w,h,t,on,fn,ns,c)=>{key(g,x,y,w,h,t,!!on,c||F.a,12.5);F.hits.push({x,y:y-4,w,h:h+8,fn,ns})},seg=(g,F,x,y,w,h,opts,sel,fn,dis)=>{g.save();if(dis)g.globalAlpha=.4;well(g,x,y,w,h,8);const cw=w/opts.length;opts.forEach((o,i)=>{if(i===sel)key(g,x+i*cw+2,y+2,cw-4,h-4,o,true,F.a,12.5);else{g.font=`600 12.5px ${SF}`;T(g,o,x+(i+.5)*cw,y+h/2+.5,Math.min(12.5,12.5*(cw-6)/g.measureText(o).width),DIM,'center')}if(!dis)F.hits.push({x:x+i*cw,y:y-5,w:cw,h:h+10,fn:()=>fn(i)})});g.restore()},mn=(g,F,x,y,w,h,t,cols)=>{key(g,x,y,w,h,'',false,F.a);g.font=`600 12.5px ${SF}`;T(g,t,x+10,y+h/2+.5,Math.min(12.5,12.5*(w-32)/g.measureText(t).width),INK);pl(g,2,(u,i)=>[x+w-18+i*4,y+h/2+(i===1?2.5:-1.5)],DIM,1.5);F.hits.push({x,y:y-4,w,h:h+8,ns:1,fn:()=>{F.menu={x,y:y+h+4,w,cols:cols()}}})},lab=(g,t,x,y,al)=>T(g,t,x,y,11,DIM,al||'left',600),dial=(g,F,l,x,y,w,h,nm,dim)=>{g.save();if(dim)g.globalAlpha=.4;const q={j:F.ix[l],x,y,w,h,big:25};sctl(g,F,q,nm);F.hits.push(q);g.restore()};
const pick=(a,sel,fn,hd,ic)=>[...(hd?[{h:hd}]:[]),...a.map((t,i)=>({t:''+t,on:i===sel,fn:()=>fn(i),ic}))];
function sync(F){const E=F.E;if(E.sel>=E.bands.length)E.sel=-1;const b=E.bands[E.sel],k=E.sel+'|'+F.ver,m=[['FREQ','f'],['GAIN','g'],['Q','q'],['THRESH','th'],['DYN RANGE','rg'],['DENSITY','dn'],['ATTACK','at'],['RELEASE','re']];if(!b){F.sk=k;return}if(F.sk!==k){F.sk=k;m.forEach(([l,p])=>{const q=F.P[F.ix[l]];F.n[F.ix[l]]=cl(q.lg?Math.log(b[p]/q.lo)/Math.log(q.hi/q.lo):(b[p]-q.lo)/(q.hi-q.lo))})}else {
  let edited=false;
  for(const [label,param] of m){
    const value=F.g(label);
    if(Math.abs(b[param]-value)>1e-8){b[param]=value;edited=true}
  }
  if(edited){F.ver++;F.sk=E.sel+'|'+F.ver}
}if(b.rs&&b.rg>0){b.rg=-b.rg;F.ver++}}
const lat=E=>{const n=(E.phase===2?[1024,2048,4096,8192][E.res]:0)+(E.bands.some(b=>b.on&&b.dy&&b.sp&&G_(b.sh))?[512,1024,2048,2048][E.res]:0);return n+' samples, '+Math.round(n/48)+' ms'};
// The selected band's HUD on the graph. Compact: power, shape, slope, FREQ / GAIN / Q and the
// Dynamic and Spectral keys with ». Turning a mode on, or », opens the dynamics section between
// GAIN and Q: a THRESH slider beside the band's live level, ATTACK and RELEASE rings and, in
// Spectral, a DENSITY slider and the Tilt key. RANGE is the ring around GAIN. « closes it.
// The graph draws in plot-local units. Paint every HUD control and record its
// target in face units, using the plot origin from the same layout pass.
// The slim bar under the graph: phase, character, analyzer, tools, instances, range, sidechain,
// more, and the output key that opens the output panel.
const bottomBar=(g,F,x,y,w,h)=>{
  const E=F.E,yy=y+(h-24)/2,H=24;let cx=x+6;
  const menu=(t,ww,cols)=>{mn(g,F,cx,yy,ww,H,t,cols);cx+=ww+6};
  const spx=E.bands.some(b=>b.on&&b.dy&&b.sp&&G_(b.sh)),resOK=E.phase===2||spx;
  menu(PHASE[E.phase],150,()=>[[...pick(PHASE,E.phase,i=>{E.phase=i},'Phase · latency '+lat(E)),
    ...(resOK?pick(RES,E.res,i=>{E.res=i},E.phase===2?'Resolution':'Resolution, spectral bands'):[])]]);
  menu(CHR[E.chr],96,()=>[E.phase===2?[{h:'Character works in Zero latency and Natural'}]:pick(CHR,E.chr,i=>{E.chr=i},'Character')]);
  menu('Analyzer: '+AM_[E.an],176,()=>[[...pick(AM_,E.an,i=>E.an=i,'Show'),{t:E.frz?'Freeze: on':'Freeze: off',on:!!E.frz,fn:()=>E.frz=+!E.frz},...pick(RES,E.ares,i=>E.ares=i,'Resolution')],
    [...pick(SPD,E.spd,i=>E.spd=i,'Speed'),...pick(ARG,E.arg,i=>E.arg=i,'Range')],pick(TLT,E.tlt,i=>E.tlt=i,'Tilt, dB per octave')]);
  const toolName=E.match?'EQ Match':E.tool===1?'Sketch':E.tool===2?'Grab':E.piano?'Piano':'Tools';
  menu(toolName,96,()=>[[{h:'Tools'},
    {t:'Piano',on:!!E.piano,fn:()=>E.piano=+!E.piano},
    {t:'Sketch a curve',on:E.tool===1,fn:()=>E.tool=E.tool===1?0:1},
    {t:'Grab a peak',on:E.tool===2,fn:()=>E.tool=E.tool===2?0:2},
    {t:'EQ Match',on:!!E.match,fn:()=>{E.match=+!E.match;F.st.mf=0}}]]);
  const n=othersOf(F).length;
  tk(g,F,cx,yy,150,H,'PRISM EQ ('+n+')',!!E.inst,()=>{E.inst=+!E.inst},1);cx+=156;
  menu('±'+E.rng+' dB',88,()=>[pick(RNG.map(r=>'±'+r+' dB'),RNG.indexOf(E.rng),i=>E.rng=RNG[i],'Display range')]);
  const u=E.bands.some(b=>b.dy&&b.ex);
  const scn=F.scn||INS,scl=scn[E.sc]||scn[0];menu('SC: '+(scl.length>13?scl.slice(0,12)+'…':scl),146,()=>[pick(scn,E.sc,i=>{E.sc=i;if(F.scn)window.__dbfPost({t:'act',a:'KEY',v:i})},u?'Side chain, keys the Ext bands':'Side chain (set a band’s Ext)')]);
  menu('More',86,()=>[[
    {t:E.ag?'Auto gain: on':'Auto gain: off',on:!!E.ag,fn:()=>E.ag=+!E.ag},
    {t:E.gq?'Gain-Q: on':'Gain-Q: off',on:!!E.gq,fn:()=>E.gq=+!E.gq},
    {t:F.ab?'Copy B to A':'Copy A to B',fn:()=>{F.alt=fSave(F);say(F,F.ab?'Copied B to A':'Copied A to B')}},
    {t:'Invert every band’s gain',fn:()=>{E.bands.forEach(b=>b.g=-b.g);F.ver++}},
    {t:'Flat (remove every band)',fn:()=>{E.bands=[];E.sel=-1;E.multi=[];F.ver++}},
    {t:'Starter: low cut, presence, air',fn:()=>{E.bands=[nb({sh:3,f:80,sl:12}),nb({f:3200,g:2,q:.9}),nb({sh:2,f:11000,g:2.5})];E.sel=1;E.multi=[];F.ver++}}]]);
  const o=F.g('OUTPUT'),ow=x+w-cx-6;
  tk(g,F,cx,yy,ow,H,Math.round(F.g('SCALE'))+'%  ·  '+(o>0?'+':'')+o.toFixed(1)+' dB',!!E.op,()=>{E.op=+!E.op},1);
};
// OUTPUT knob, SCALE and PAN sliders, polarity and auto gain, over the graph's bottom right.
function drawOutputPanel(g,F,G,width){
  const E=F.E,hits=F.hudHits;if(!E.op)return;
  const plot=F.items.find(item=>item.fn===DISP),ox=plot.x+6,oy=plot.y+(plot.ty||6);
  const w=356,h=164,x=ox+width-w-8,y=oy+G.ph-h-8;
  g.save();g.translate(-ox,-oy);
  rr(g,x,y,w,h,18,'rgba(28,31,38,.94)','rgba(255,255,255,.28)',1);
  hits.push({x,y,w,h,ns:1,fn(){}});
  const ctl=q=>{sctl(g,F,q);hits.push(q)};
  ctl({x:x+8,y:y+14,w:120,h:144,big:36,j:F.ix['OUTPUT']});
  ctl({x:x+134,y:y+14,w:56,h:144,sl:1,j:F.ix['SCALE']});
  ctl({x:x+192,y:y+14,w:56,h:144,sl:1,j:F.ix['PAN']});
  const kb=(dy,t,on,fn)=>{key(g,x+256,y+dy,88,30,t,on,F.a,12.5);hits.push({x:x+256,y:y+dy,w:88,h:30,fn})};
  kb(14,'✕ Close',false,()=>{E.op=0});
  kb(56,'Ø Polarity',!!E.inv,()=>{E.inv=+!E.inv});
  kb(98,'Auto gain',!!E.ag,()=>{E.ag=+!E.ag});
  if(E.ag)T(g,(F.st.auto>0?'+':'')+(F.st.auto||0).toFixed(1)+' dB',x+300,y+144,11.5,DIM,'center');
  g.restore();
}
// The song's PRISM EQs, sliding up from the bottom bar: each one's analyzer, curve and bands; the
// picked one glows red where its sound piles up on another's. The app sends them (dbface_host.js
// __dbf.others); the browser shows this window and two made-up ones.
const othersOf=F=>{
  if(F.oth&&F.oth.length)return F.oth;
  const s=F.st,pre=s&&s.pre,spec=Array.from({length:96},(_,i)=>{const f=20*Math.pow(1000,i/95);if(!pre)return -70;const k=Math.round(cl(hzU(f))*(N-1));return pre[k]});
  const fake=(q,tilt,bands)=>({name:OTH[q],place:'Audio FX 1',bands,spec:spec.map((v,i)=>v-Math.abs(i/95-tilt)*30-4+Math.sin(i*.6+q)*2)});
  return [{name:'This track',place:'Audio FX 1',cur:1,bands:F.E.bands,spec},
    fake(0,.15,[nb({f:60,g:3,q:1})]),fake(1,.7,[nb({f:4000,g:2,q:.8}),nb({sh:3,f:40,sl:24})])];
};
const postOf=(o,f,gq)=>{let c=0;for(const b of o.bands||[])if(b.used!==0&&b.on)c+=mag(b,b.g,f,gq);return c};
function drawInstances(g,F,G,width){
  const E=F.E,s=F.st,hits=F.hudHits,want=E.inst?1:0;
  s.ip=s.ip??0;s.ip+=(want-s.ip)*.28;if(Math.abs(want-s.ip)<.004)s.ip=want;else if(window.__dbfRepaint)requestAnimationFrame(window.__dbfRepaint)  // keep painting until the slide ends
  if(s.ip<=0)return;
  const plot=F.items.find(item=>item.fn===DISP),ox=plot.x+6,oy=plot.y+(plot.ty||6);
  const list=othersOf(F),full=G.ph,H=full*(1-(1-s.ip)**3),x=ox,y=oy+full-H,w=width;
  if(E.isel==null||E.isel>=list.length)E.isel=Math.max(0,list.findIndex(o=>o.cur));
  g.save();g.translate(-ox,-oy);
  g.beginPath();g.rect(x,y,w,H);g.clip();
  rr(g,x,y,w,full,14,'#101217','rgba(255,255,255,.22)',1);
  hits.push({x,y,w,h:H,ns:1,fn(){}});
  T(g,'Instances',x+18,y+24,15,INK,'left',700);
  T(g,list.length===1?'1 PRISM EQ in this song':list.length+' PRISM EQs in this song · red = where the picked one clashes',x+110,y+24.5,12,DIM,'left',500);
  key(g,x+w-48,y+10,34,28,'✕',false,F.a,13);hits.push({x:x+w-48,y:y+10,w:34,h:28,ns:1,fn:()=>{E.inst=0}});
  const top=y+48,rh=Math.min(132,(full-58)/Math.max(1,list.length)),gx=x+196,gw=w-212;
  const posts=list.map(o=>(o.spec||[]).map((v,i)=>v+postOf(o,20*Math.pow(1000,i/95),E.gq)));
  const sel=E.isel,X=i=>gx+cl(hzU(20*Math.pow(1000,i/95)))*gw;
  list.forEach((o,r)=>{
    const ry=top+r*rh,gh=rh-12,mid=ry+gh/2,rng=o.rng||12,picked=r===sel,c=picked?F.a:'rgba(255,255,255,.5)';
    rr(g,x+10,ry,w-20,gh,10,picked?'rgba(255,255,255,.06)':'rgba(255,255,255,.025)',picked?A(F.a,.6):'rgba(255,255,255,.1)',1);
    T(g,o.name,x+24,ry+20,13.5,INK,'left',700);
    T(g,(o.place||'')+(o.off?' · bypassed':''),x+24,ry+38,11.5,DIM,'left',500);
    if(o.cur)T(g,'This window',x+24,ry+58,11.5,F.a,'left',600);
    else{key(g,x+22,ry+50,64,26,'Open',false,F.a,12);hits.push({x:x+22,y:ry+50,w:64,h:26,ns:1,fn:()=>{if(window.__dbfPost)window.__dbfPost({t:'act',a:'OPEN INSTANCE',v:r})}})}
    g.save();g.beginPath();g.rect(gx,ry+2,gw,gh-4);g.clip();
    sg(g,gx,mid,gx+gw,mid,'rgba(255,255,255,.12)',1);
    const sy=v=>ry+gh-cl((v+90)/96)*(gh-4),p=posts[r];
    if(p.length){g.beginPath();g.moveTo(X(0),ry+gh);p.forEach((v,i)=>g.lineTo(X(i),sy(v)));g.lineTo(X(p.length-1),ry+gh);g.closePath();g.fillStyle=picked?A(F.a,.28):'rgba(255,255,255,.12)';g.fill()}
    // Where the picked one and any other are both loud and close in level, a red glow.
    if(picked&&list.length>1)for(let i=0;i<p.length;i++){let m=-200;posts.forEach((q,k)=>{if(k!==r&&q[i]!=null)m=Math.max(m,q[i])});const both=Math.min(p[i],m),near=p[i]-m<12&&m-p[i]<18;const a=near?cl((both+48)/30)*.5:0;if(a>.03){const x0=X(i),x1=X(Math.min(p.length-1,i+1));const gr2=g.createLinearGradient(0,ry,0,ry+gh);gr2.addColorStop(0,'rgba(255,60,50,0)');gr2.addColorStop(1,`rgba(255,60,50,${a})`);g.fillStyle=gr2;g.fillRect(x0-1,ry,x1-x0+2,gh)}}
    const cy=f=>mid-cl(postOf(o,f,E.gq)/rng,-1,1)*(gh/2-6);
    pl(g,119,(u,i)=>{const f=uHz(i/119);return[gx+i/119*gw,cy(f)]},c,1.6);
    const nodes=(o.bands||[]).map((b,k)=>b.used===0?null:{b,k,s:b.s??k,x:gx+hzU(b.f)*gw,y:mid-cl((G_(b.sh)?b.g:0)/rng,-1,1)*(gh/2-6)}).filter(Boolean);
    nodes.forEach(n=>{const pk=E.ipk&&E.ipk.r===r&&E.ipk.s===n.s;ci(g,n.x,n.y,pk?7:5,n.b.on?pc(n.k):'#4a4e54',pk?'#fff':'rgba(0,0,0,.6)',pk?2:1)});
    T(g,'±'+rng+' dB',gx+gw-8,ry+14,10.5,DIM,'right');
    // The picked node's frequency and gain, beside it while it is held.
    const held=s.idr&&s.idr.r===r&&nodes.find(n=>n.s===s.idr.s);
    if(held){const up=held.y-ry>26;T(g,hz(held.b.f)+(G_(held.b.sh)?'  '+sd(held.b.g)+' dB':''),cl(held.x,gx+50,gx+gw-50),held.y+(up?-15:17),11,INK,'center',600)}
    g.restore();
    hits.push({x:gx,y:ry,w:gw,h:gh,ns:1,fn:()=>{E.isel=r}});
    nodes.forEach(n=>hits.push(instNode(F,r,o,n,{gx,gw,ry,gh,mid,rng})));
  });
  g.restore();
}
// A node in the instances panel: a tap picks it, a drag moves it (frequency across, gain up and
// down, from where it was pressed). This window's own bands change here; another track's go to its
// PRISM EQ (UI/PrismInstanceFeed.swift `editBand`, one undo step per drag).
const instRow=(F,r)=>othersOf(F)[r],instBand=(o,sl)=>o&&(o.bands||[]).find((b,k)=>(b.s??k)===sl);
function instNode(F,r,o,n,L){
  const E=F.E,s=F.st,R=14,cur=!!o.cur,send=m=>{if(!cur&&window.__dbfPost)window.__dbfPost({t:'act',a:'INSTANCE BAND',v:{r,s:n.s,...m}})};
  const own=()=>{const i=E.bands.findIndex((b,k)=>(b.s??k)===n.s);return i<0?(E.bands[n.k]?n.k:-1):i};
  const finish=()=>{const d=s.idr;s.idr=null;if(d)send({ph:'up'});F.dirty=true};
  return {x:n.x-R,y:n.y-R,w:R*2,h:R*2,ns:cur?0:1,ptr:{
    down(F_,lx,ly){E.isel=r;E.ipk={r,s:n.s};s.idr={r,s:n.s,px:n.x-R+lx,py:n.y-R+ly,f0:n.b.f,g0:n.b.g,sh:n.b.sh,mv:0};
      if(cur){const i=own();if(i>=0){E.sel=i;E.multi=[];F.ver++}}else send({ph:'down'});F.dirty=true},
    move(F_,lx,ly){const d=s.idr;if(!d)return;const dx=n.x-R+lx-d.px,dy=n.y-R+ly-d.py;if(!d.mv&&Math.hypot(dx,dy)<3)return;d.mv=1;
      const f=cl(uHz(cl(hzU(d.f0)+dx/L.gw)),10,30000),gn=G_(d.sh)?cl(d.g0-dy/(L.gh/2-6)*L.rng,-L.rng,L.rng):null;
      const rb=instBand(instRow(F,r),n.s);if(rb){rb.f=f;if(gn!=null)rb.g=gn}
      if(cur){const i=own();if(i<0)return;const b=E.bands[i];b.f=f;if(gn!=null)b.g=cl(gn/Math.max(.01,F.g('SCALE')/100),-36,36);F.ver++}
      else send(gn!=null?{ph:'move',f,g:gn}:{ph:'move',f});F.dirty=true},
    up:finish,cancel:finish}};
}
// Adding and picking bands on the graph.
// The shape a new band takes where it is made: shelves at the far ends, a bell in between.
const newShape=f=>f<40?1:f>12000?2:0;
// The overall curve's gain under x, when there are bands.
const curveAt=(F,G,x)=>{const t=F.st.tot;if(!t||!F.E.bands.length)return null;return t[Math.round(cl((x-G.l)/G.pw)*(N-1))]};
// The band whose coloured area (between 0 dB and its own curve) is under the point; the selected one first.
function areaHit(F,x,y,G){
  const E=F.E,f=G.f(x),y0=G.y(0);let best=-1,bv=1;
  E.bands.forEach((b,i)=>{if(!b.on)return;const v=mag(b,sg_(F,b),f,E.gq),yv=G.y(v);if(Math.abs(v)<1||y<Math.min(y0,yv)-4||y>Math.max(y0,yv)+4)return;const k=Math.abs(v)+(i===E.sel?100:0);if(k>bv){bv=k;best=i}});
  return best;
}
// Pointer hover (mouse or trackpad): a faint preview of the band a double tap would add there.
function hover(F,qx,qy){
  const plot=F.items&&F.items.find(item=>item.fn===DISP),G=F.lastG,s=F.st;
  if(!plot||!G||!s)return false;
  const x=qx-plot.x-6,y=qy-plot.y-(plot.ty||6),r=F.hudRect;
  const on=qx!=null&&x>G.l&&x<G.l+G.pw&&y>0&&y<G.ph&&!(r&&qx>=r.x&&qx<=r.x+r.w&&qy>=r.y&&qy<=r.y+r.h)&&!F.menu;
  const hv=on?{x,y}:null;
  if(!hv&&!s.hv)return false;
  s.hv=hv;F.dirty=true;return true;
}
function drawPreview(g,F,G){
  const s=F.st,E=F.E,p=s.hv;
  if(!p||s.dr||E.tool||E.bands.length>=24||hit(F,p.x,p.y,G)>=0)return;
  const c=curveAt(F,G,p.x),onCurve=c!=null&&Math.abs(p.y-G.y(c))<9;
  if(!onCurve&&areaHit(F,p.x,p.y,G)>=0)return;
  const f=G.f(p.x),b={sh:newShape(f),f,q:NEW_BAND_Q},gn=onCurve?(G.d(p.y)<0?-3:3):cl(G.d(p.y),-36,36);
  g.setLineDash([4,4]);
  pl(g,N-1,(u,i)=>[G.l+us[i]*G.pw,G.y(cl(mag(b,gn,fr[i],E.gq),-E.rng*2,E.rng*2))],'rgba(255,255,255,.35)',1.2);
  g.setLineDash([]);
  ci(g,p.x,onCurve?G.y(c):p.y,4,'rgba(255,255,255,.5)');
}
// A band is dynamic while its range is not zero: turning Dynamic on gives it -6 dB to move by,
// and a range brought back to zero turns it off.
function setDyn(b,on){
  if(on){b.dy=1;if(Math.abs(b.rg)<.25)b.rg=-6}
  else{b.dy=0;b.sp=0;b.rs=0;b.rg=0}
}
function settleRange(b){if(Math.abs(b.rg)<.25){b.rg=0;setDyn(b,false)}else b.dy=1}
const hz1=f=>f.toFixed(1)+' Hz';
// The selected Bell or Shelf band's graph handles: the range handle (under the node until the
// band is dynamic, then at the far end of its range) and, with Free triggering, the side-chain
// low and high cuts as two daggers on a bar just above the band's card, the band between them
// glowing in the band's colour.
function bandHandles(F,G){
  const E=F.E,b=E.bands[E.sel];
  if(!b||!G_(b.sh))return null;
  const[nx,ny]=npt(F,b,G);
  let ry=b.dy?G.y(sg_(F,b)+b.rg):ny+20;
  if(Math.abs(ry-ny)<18)ry=ny+(ry<ny?-18:18);
  ry=cl(ry,10,G.ph-CARD_H-22);
  const out={b,nx,ny,ry};
  if(b.dy&&b.tf){out.fy=G.ph-CARD_H-22;out.lo=cl(G.x(b.tlo),G.l,G.l+G.pw);out.hi=cl(G.x(b.thi),G.l,G.l+G.pw)}
  return out;
}
function graphHandles(g,F,G){
  const h=bandHandles(F,G),s=F.st;
  if(h){
    const c=pc(F.E.sel),k=F.st.dr&&F.st.dr.hd==='rg';
    g.fillStyle=k?A(c,.95):'rgba(205,210,218,.75)';
    g.beginPath();g.moveTo(h.nx-5,h.ry-2);g.lineTo(h.nx+5,h.ry-2);g.lineTo(h.nx,h.ry-8);g.closePath();g.fill();
    g.beginPath();g.moveTo(h.nx-5,h.ry+2);g.lineTo(h.nx+5,h.ry+2);g.lineTo(h.nx,h.ry+8);g.closePath();g.fill();
    if(h.fy!=null){
      // the side-chain band glows in the band's colour: a wash over the frequencies it listens to,
      // brightest at its bar, and the bar and daggers lit
      const wash=g.createLinearGradient(0,0,0,h.fy);wash.addColorStop(0,A(c,0));wash.addColorStop(1,A(c,.2));
      g.fillStyle=wash;g.fillRect(h.lo,0,Math.max(0,h.hi-h.lo),h.fy);
      sg(g,h.lo,0,h.lo,h.fy,A(c,.35),1);sg(g,h.hi,0,h.hi,h.fy,A(c,.35),1);
      g.save();g.shadowColor=c;g.shadowBlur=12;
      sg(g,h.lo,h.fy,h.hi,h.fy,A(c,.9),2.5);
      for(const dx of[h.lo,h.hi]){
        g.fillStyle=c;
        g.beginPath();g.moveTo(dx-4,h.fy+5);g.lineTo(dx+4,h.fy+5);g.lineTo(dx,h.fy-11);g.closePath();g.fill();
      }
      g.restore();
    }
  }
  if(s.tip){
    g.font='600 12px '+SF;
    const tw=g.measureText(s.tip.t).width+18,bx_=cl(s.tip.x+14,G.l,G.l+G.pw-tw),by_=cl(s.tip.y-34,4,G.ph-26);
    rr(g,bx_,by_,tw,22,6,'rgba(20,22,27,.94)','rgba(255,255,255,.22)',1);
    T(g,s.tip.t,bx_+9,by_+11.5,12,INK,'left',600);
  }
}
function handleAt(F,x,y,G){
  const h=bandHandles(F,G),i=F.E.sel;
  if(!h)return null;
  if(h.fy!=null&&Math.abs(y-h.fy)<16){
    const dl=Math.abs(x-h.lo),dh=Math.abs(x-h.hi);
    if(Math.min(dl,dh)<12)return{hd:dl<=dh?'lo':'hi',i};
  }
  if(Math.abs(x-h.nx)<12&&Math.abs(y-h.ry)<11)return{hd:'rg',i,y0:y,r0:h.b.rg};
  return null;
}
function dragHandle(F,k,x,y,G){
  const b=F.E.bands[k.i],n='Band '+(k.i+1);
  if(!b)return;
  let t;
  if(k.hd==='rg'){
    b.rg=Math.round(cl(k.r0+G.d(y)-G.d(k.y0),-30,b.rs?0:30)*10)/10;
    if(Math.abs(b.rg)>=.25)b.dy=1;
    t=n+' dynamic range: '+(b.rg>0?'+':'')+b.rg.toFixed(1)+' dB';
  }else if(k.hd==='lo'){
    b.tlo=Math.min(cl(G.f(x),10,30000),b.thi/1.1);
    t=n+' side chain low frequency: '+hz1(b.tlo);
  }else{
    b.thi=Math.max(cl(G.f(x),10,30000),b.tlo*1.1);
    t=n+' side chain high frequency: '+hz1(b.thi);
  }
  F.st.tip={x,y,t};F.ver++;F.dirty=true;
}
function endHandle(F,k){
  const b=F.E.bands[k.i];
  F.st.tip=null;
  if(b&&k.hd==='rg')settleRange(b);
  F.ver++;F.dirty=true;
}
// Alt (Option) + wheel over a Bell or Shelf node, or anywhere with one selected: its range.
function altWheel(F,qx,qy,dy){
  const E=F.E,plot=F.items&&F.items.find(item=>item.fn===DISP),G=F.lastG;
  if(!plot||!G)return false;
  let i=hit(F,qx-plot.x-6,qy-plot.y-(plot.ty||6),G);
  if(i<0)i=E.sel;
  const b=E.bands[i];
  if(!b||!G_(b.sh))return false;
  if(E.sel!==i){E.sel=i;E.multi=[]}
  b.rg=Math.round(cl(b.rg-dy*.01,-30,b.rs?0:30)*10)/10;
  settleRange(b);
  F.ver++;F.dirty=true;
  return true;
}
// The selected band's HUD, docked along the foot of the graph under its node (it never sits over
// the node). Header: power, the band, its shape, More (widens the card to the right), Listen (hold), delete,
// close. FREQUENCY, GAIN and Q are flat rings (a cut's GAIN place shows its slope, dragged
// sideways or tapped for the list). Under them the Dynamic and Spectral switches and the stereo
// placement. A dynamic band adds RANGE, ATTACK and RELEASE as numbers dragged up and down and the
// THRESHOLD column on the right (a vertical slider on a dB scale, the band's live level beside
// it); the range shows in red inside the GAIN ring. A spectral band adds its DENSITY slider.
const CARD_H=214;
const HUD_RED='#e0533f';
function prismRing(g,F,cx,cy,r,n,tint,label,value,unit,bi){
  const a0=Math.PI*.75,sw=Math.PI*1.5;
  T(g,label,cx,cy-r-14,12,DIM,'center',500);
  g.lineCap='round';g.lineWidth=4;g.beginPath();g.arc(cx,cy,r,a0,a0+sw);g.strokeStyle='rgba(255,255,255,.13)';g.stroke();
  const c=bi?.5:0,lo=Math.min(c,n),hi=Math.max(c,n);
  if(hi-lo>.002){g.beginPath();g.arc(cx,cy,r,a0+sw*lo,a0+sw*hi);g.strokeStyle=tint;g.stroke()}
  g.lineCap='butt';const a=a0+sw*n;ci(g,cx+Math.cos(a)*r,cy+Math.sin(a)*r,4.2,'#fff');
  T(g,value,cx,cy-(unit?4:0),value.length>5?13:15,INK,'center',700);if(unit)T(g,unit,cx,cy+12,10,DIM,'center',500);
}
function drawBandHUD(g,F,G,width) {
  const hits = F.hudHits || (F.hudHits = []);
  hits.length = 0;
  F.hudRect = null;
  const E = F.E, band = E.bands[E.sel];
  if (!band) return;
  const plot = F.items.find(item => item.fn === DISP);
  const ox = plot.x + 6, oy = plot.y + (plot.ty || 6);
  const [nodeX] = npt(F,band,G);
  const canMove = G_(band.sh), cut = CUT(band.sh), dynamic = canMove && !!band.dy, spectral = dynamic && !!band.sp;
  // One height for every band. Dynamic and Spectral slide their controls out to the right of the
  // card, More slides out after them; the card's left edge stays put unless the graph has no room
  // on the right. Each part slides open and shut (hudTween, dbface_hud.js).
  const L = 350, DW = 300, SPW = 180, MW = 200, h = 26 + 92 + 38 + 6;
  const ms = F.pm || (F.pm = {}), ds = F.pd || (F.pd = {});
  hudTween(ms,'a',ms.open ? 1 : 0); hudTween(ds,'d',dynamic ? 1 : 0); hudTween(ds,'s',spectral ? 1 : 0);
  const m = hudTV(ms.a), dA = hudTV(ds.d), sA = hudTV(ds.s);
  if ((hudMoving(ms.a) || hudMoving(ds.d) || hudMoving(ds.s)) && window.__dbfRepaint) window.__dbfRepaint();
  const dx = L, spx = L + DW * dA, base = spx + SPW * sA, w = base + MW * m;
  const xc = cl(nodeX - L / 2, 8, width - base - 8), xo = Math.max(8, Math.min(xc, width - base - MW - 8));
  const x = ox + xc + (xo - xc) * m, y = oy + G.ph - h - 8;
  g.save();
  g.translate(-ox,-oy);
  const tint = pc(E.sel);
  shadowCard(g,x,y,w,h,14,'rgba(26,30,36,.92)');
  rr(g,x,y,w,h,14,gv(g,y,y+h,A(tint,.16),'rgba(255,255,255,.02)'));
  g.beginPath();g.roundRect(x+.5,y+.5,w-1,h-1,14);g.strokeStyle='rgba(255,255,255,.22)';g.lineWidth=1;g.stroke();
  F.hudRect = {x,y,w,h};
  hits.push({x,y,w,h,ns:1,fn() {}}); // Card padding consumes a press too.
  const icon = (bx,by,draw,action,ns=true,ptr) => { draw(bx+14,by+12); hits.push(ptr?{x:bx,y:by,w:28,h:24,ns,ptr}:{x:bx,y:by,w:28,h:24,ns,fn:action}); };
  // Header.
  ar(g,x+22,y+13.5,6,-Math.PI*.3,Math.PI*1.3,band.on?tint:DIM,1.8);sg(g,x+22,y+6.5,x+22,y+13.5,band.on?tint:DIM,1.8);
  hits.push({x:x+8,y:y+1,w:28,h:24,fn:() => { band.on = +!band.on; F.ver++; }});
  T(g,band.on?'On':'Off',x+22,y+13,1,'rgba(0,0,0,0)','center');   // the power key's name, for touch tests and voice control
  T(g,'Band '+(E.sel+1),x+42,y+13.5,12.5,INK,'left',700);
  g.font=`700 12.5px ${SF}`;const sx0=x+42+g.measureText('Band '+(E.sel+1)).width+10;
  const shape={x:sx0,y:y+4,w:84,h:18};
  rr(g,shape.x,shape.y,shape.w,shape.h,5,'rgba(255,255,255,.07)');T(g,SHP[band.sh],shape.x+9,shape.y+9.5,11.5,INK,'left',600);pl(g,2,(_,i)=>[shape.x+shape.w-15+i*3.5,shape.y+8+(i===1?3:0)],DIM,1.4);
  hits.push({...shape,ns:true,fn:() => { F.menu = {x:shape.x, y:shape.y+shape.h+2, w:150, cols:[pick(SHP,band.sh,i => { band.sh = i; F.ver++; },'Shape',1)]}; }});
  const rx = x + w - 12;
  icon(rx-26,y+1,(cx,cy)=>T(g,'✕',cx,cy,14,DIM,'center',500),() => { E.sel = -1; E.multi = []; F.ver++; });
  icon(rx-52,y+1,(cx,cy)=>{rr(g,cx-5,cy-4,10,11,2,null,DIM,1.5);sg(g,cx-7,cy-5,cx+7,cy-5,DIM,1.5);sg(g,cx-2,cy-8,cx+2,cy-8,DIM,1.5)},() => { E.bands.splice(E.sel,1); E.sel = -1; E.multi = []; F.ver++; });
  T(g,'Delete band',rx-38,y+13,1,'rgba(0,0,0,0)','center');
  const hear = on => () => { E.solo = on ? E.sel : null; F.ver++; F.dirty = true; };
  icon(rx-78,y+1,(cx,cy)=>{const c=E.solo===E.sel?tint:DIM;ar(g,cx,cy+1,6,Math.PI,0,c,1.6);rr(g,cx-7.5,cy,3.5,6,1.5,c);rr(g,cx+4,cy,3.5,6,1.5,c)},null,1,{down:hear(true),move() {},up:hear(false)});
  T(g,'Listen',rx-64,y+13,1,'rgba(0,0,0,0)','center');
  // More: its arrow points the way the card slides (right to open, back left to close).
  const more = {x:rx-78-64,y:y+4,w:60,h:18}, mOn = !!ms.open, d = mOn ? -1 : 1;
  rr(g,more.x,more.y,more.w,more.h,5,mOn?A(tint,.3):'rgba(255,255,255,.07)');pl(g,2,(_,i)=>[more.x+10+(i===1?3.5*d:0)+(mOn?3.5:0),more.y+5+i*4],INK,1.5);T(g,'More',more.x+20,more.y+9.5,11.5,INK,'left',600);
  hits.push({...more,ns:true,fn:() => { ms.open = +!ms.open; F.ver++; window.__dbfRepaint && window.__dbfRepaint(); }});
  const order = E.bands.map((_,i) => i).sort((a,b) => E.bands[a].f - E.bands[b].f), at = order.indexOf(E.sel);
  const step = d2 => () => { E.sel = order[(at+d2+order.length)%order.length]; E.multi = []; F.ver++; };
  // A part that slides out of the card's right side: it eases in from 24 units to the left, fading
  // up, clipped to the card, with a hairline on its left edge. Its controls answer while it is open.
  const part = (left,a,draw) => {
    if (a <= .001) return;
    g.save(); g.beginPath(); g.roundRect(x, y, w, h, 14); g.clip(); g.globalAlpha = a;
    sg(g,x+left,y+34,x+left,y+h-12,'rgba(255,255,255,.1)',1);
    draw(x + left - (1 - a) * 24);
    g.restore();
  };
  // A key that lights in the band's colour while on.
  const chip = (bx,by,bw,text,on,fn,live,name) => {
    rr(g,bx,by,bw,28,8,on?A(tint,.3):'rgba(255,255,255,.07)'); T(g,text,bx+bw/2,by+14.5,11.5,on?INK:DIM,'center',600);
    if (name) T(g,name,bx+bw/2,by+14,1,'rgba(0,0,0,0)','center');
    if (live) hits.push({x:bx,y:by,w:bw,h:28,fn});
  };
  // A switch row: the pill and its name.
  const toggle = (bx,by,bw,text,on,fn,live) => {
    rr(g,bx,by,bw,28,8,on?A(tint,.26):'rgba(255,255,255,.07)');
    rr(g,bx+8,by+7,24,14,7,on?tint:'rgba(255,255,255,.22)');ci(g,on?bx+25:bx+15,by+14,5,'#fff');
    T(g,text,bx+40,by+14.5,12,INK,'left',600);
    if (live) hits.push({x:bx,y:by,w:bw,h:28,fn});
  };
  // DYNAMIC: the threshold column, then RANGE, ATTACK and RELEASE (numbers dragged up and down,
  // a double tap resets), the detector switches and the trigger.
  part(dx,dA,sx => {
    const TH = 80, tx = sx, auto = !!band.au;
    T(g,'Threshold',tx+TH/2,y+40,12,DIM,'center',500);
    T(g,auto?'Auto':(band.th>0?'+':'')+band.th.toFixed(1).replace('-','−')+' dB',tx+TH/2,y+57,13.5,auto?tint:INK,'center',700);
    const y0 = y+72, y1 = y+h-12, sxl = tx+18, Y = d => mix(y1,y0,cl((d+80)/80));
    rr(g,sxl-2,y0,4,y1-y0,2,'rgba(255,255,255,.14)');
    const ty = Y(band.th);
    if (!auto) rr(g,sxl-2,ty,4,y1-ty,2,tint);
    for (let d=0; d>=-72; d-=6) { const yy = Y(d), major = d%24===0; sg(g,sxl+8,yy,sxl+(major?15:12),yy,'rgba(255,255,255,'+(major?.4:.2)+')',1); if (major) T(g,(''+d).replace('-','−'),tx+TH-8,yy,11,DIM,'right',500); }
    const level = F.st.lv ? F.st.lv[E.sel] : null;
    if (level != null && level > -80) { const top2 = Y(level); rr(g,sxl+4,top2,3,y1-top2,1.5,A(tint,.8)); if (!auto && top2 < ty) rr(g,sxl+4,top2,3,ty-top2,1.5,HUD_RED); }
    if (!auto) { g.save();g.shadowColor='rgba(0,0,0,.6)';g.shadowBlur=6;g.shadowOffsetY=2;rr(g,sxl-11,ty-3,22,6,3,'#f5f7fa');g.restore(); }
    const setThr = (_,__,ly) => { if (band.au) return; const v = Math.round(cl((y1-(y0-10+ly))/(y1-y0))*800)/10-80; if (band.th !== v) { band.th = v; F.ver++; F.dirty = true; } };
    if (dynamic) hits.push({x:tx,y:y0-10,w:TH,h:y1-y0+20,ptr:{down:setThr,move:setThr,up:setThr}});
    const nx = tx+TH+4, NW = DW-TH-16, nw = NW/3;
    sg(g,nx-4,y+34,nx-4,y+h-12,'rgba(255,255,255,.06)',1);
    [['DYN RANGE','Range'],['ATTACK','Attack'],['RELEASE','Release']].forEach(([label,caption],i) => {
      const j=F.ix[label],p=F.P[j],cx=nx+nw*(i+.5);
      T(g,caption,cx,y+40,12,DIM,'center',500);
      let v = String(show(p,F.n[j]));
      if (label==='DYN RANGE') v = (band.rg>0?'+':band.rg<0?'−':'')+Math.abs(band.rg).toFixed(1)+' dB';
      T(g,v,cx,y+60,14.5,label==='DYN RANGE'&&band.rg<0?'#ff8a78':INK,'center',700);
      if (dynamic) hits.push({x:cx-nw/2,y:y+28,w:nw,h:50,j});
    });
    const half = (NW-6)/2, by = y+86;
    chip(nx,by,half,'Auto threshold',auto,() => { band.au = +!band.au; F.ver++; },dynamic);
    chip(nx+half+6,by,half,'Side chain key',!!band.ex,() => { band.ex = +!band.ex; F.ver++; },dynamic);
    T(g,'Trigger',nx,y+134.5,12,DIM,'left',500);
    const tw2 = (NW-56-6)/2;
    ['Band','Free'].forEach((t,i) => chip(nx+56+i*(tw2+6),y+120,tw2,t,(band.tf?1:0)===i,() => { band.tf = i; F.ver++; },dynamic,'Trigger: '+t));
  });
  // SPECTRAL: DENSITY (a horizontal slider with a triangle grabber), Tilt and Resonance.
  part(spx,sA,sx => {
    const x0 = sx+12, x1 = sx+SPW-14, ty = y+70;
    T(g,'Spectral density',x0-2,y+40,12,DIM,'left',500);
    T(g,Math.round(band.dn)+'%',x1+2,y+40,13.5,INK,'right',700);
    rr(g,x0,ty-1.5,x1-x0,3,1.5,'rgba(255,255,255,.16)');
    const kx = x0+(x1-x0)*band.dn/100;
    rr(g,x0,ty-1.5,kx-x0,3,1.5,tint);
    pg(g,[[kx-7,ty-12],[kx+7,ty-12],[kx,ty-1]],'#f5f7fa');
    T(g,'DENSITY '+Math.round(band.dn)+'%',kx,ty-6,1,'rgba(0,0,0,0)','center');   // the grabber's name, for touch tests and voice control
    const setDensity = (_,lx) => { const v = Math.round(cl((sx+lx-x0)/(x1-x0))*100); if (band.dn !== v) { band.dn = v; F.ver++; F.dirty = true; } };
    if (spectral) hits.push({x:sx,y:y+52,w:SPW,h:30,ptr:{down:setDensity,move:setDensity,up:setDensity}});
    toggle(sx+8,y+86,SPW-16,'Tilt',!!band.tl,() => { band.tl = +!band.tl; F.ver++; },spectral);
    toggle(sx+8,y+120,SPW-16,'Resonance',!!band.rs,() => { band.rs = +!band.rs; if (band.rs) band.rg = -Math.abs(band.rg); F.ver++; },spectral);
  });
  // MORE: band steps and Invert gain.
  part(base,m,sx => {
    const sw2 = MW - 18, live = ms.open && m > .99;
    T(g,(E.sel+1)+' of '+E.bands.length,sx+8,y+46,11,DIM,'left',600);
    chip(sx+8,y+56,(sw2-6)/2,'‹ Previous',false,step(-1),live);
    chip(sx+8+(sw2+6)/2,y+56,(sw2-6)/2,'Next band ›',false,step(1),live);
    if (canMove) chip(sx+8,y+90,sw2,'Invert gain',false,() => { band.g = -band.g; F.ver++; },live);
  });
  sg(g,x+12,y+26,x+w-12,y+26,'rgba(255,255,255,.1)',1);
  // Rings.
  const cw = (L-24)/3, ry = y+26+56, R = 25;
  const ringAt = (i,label,caption,unitless) => {
    const j=F.ix[label],p=F.P[j],n=F.n[j],cx=x+12+cw*(i+.5),s=String(show(p,n)),m=s.match(/^(.*?[\d.]+)\s*([^\d\s].*)?$/);
    prismRing(g,F,cx,ry,R,n,tint,caption,m?m[1]:s,m&&!unitless?m[2]||'':'',label==='GAIN');
    hits.push({x:cx-cw/2,y:y+28,w:cw,h:88,j});
    return cx;
  };
  ringAt(0,'FREQ','Frequency');
  if (canMove) {
    const gx = ringAt(1,'GAIN','Gain');
    // RANGE in red inside the GAIN ring, from the gain to where the band can move to.
    if (dynamic) {
      const a0 = Math.PI*.75, sw = Math.PI*1.5, at2 = v => a0 + sw*cl((v+36)/72), r2 = R-7;
      g.beginPath(); g.arc(gx,ry,r2,a0,a0+sw); g.strokeStyle='rgba(255,255,255,.06)'; g.lineWidth=3; g.stroke();
      const from = at2(band.g), to = at2(band.g+band.rg);
      g.beginPath(); g.arc(gx,ry,r2,Math.min(from,to),Math.max(from,to)); g.strokeStyle=HUD_RED; g.lineWidth=3; g.lineCap='round'; g.stroke(); g.lineCap='butt';
      const live = F.st.dm && F.st.dm[E.sel];
      if (live) { const b2 = at2(band.g+live); g.beginPath(); g.arc(gx,ry,r2,Math.min(from,b2),Math.max(from,b2)); g.strokeStyle='#f0c040'; g.lineWidth=3; g.stroke(); }
    }
  } else if (cut) {
    // A cut's slope: drag it sideways to step through the slopes, tap it for the list.
    const slope = v => v === 192 ? 'Brickwall' : v+' dB/oct';
    const sx1 = x+12+cw, sy1 = y+28, cx = sx1+cw/2;
    T(g,'Slope',cx,ry-R-14,12,DIM,'center',500);
    T(g,slope(band.sl),cx,ry,14,INK,'center',700);
    pl(g,2,(_,i)=>[cx-4+i*4,ry+14+(i===1?3:0)],'rgba(255,255,255,.22)',1.4);
    let from = null;
    const slide = (_,lx) => {
      if (!from) return;
      if (Math.abs(lx-from.x) > 4) from.moved = true;
      const v = SLP[cl(from.i+Math.round((lx-from.x)/15),0,SLP.length-1)];
      if (band.sl !== v) { band.sl = v; F.ver++; F.dirty = true; }
    };
    hits.push({x:sx1,y:sy1,w:cw,h:88,ptr:{
      down:(_,lx) => { from = {x:lx,i:SLP.indexOf(band.sl),moved:false}; },
      move:slide,
      up:(_,lx) => {
        slide(_,lx);
        if (from && !from.moved) F.menu = {x:sx1, y:sy1+70, w:150, cols:[pick(SLP.map(slope),SLP.indexOf(band.sl),i => { band.sl = SLP[i]; F.ver++; },'Slope')]};
        from = null;
      }}});
  }
  ringAt(2,'Q',cut?'Reso':'Q',true);
  // Switches and the stereo placement.
  const py = y+26+92, pw2 = (L-24-12)/3;
  const pill = (i,text,on,live,action) => {
    const bx = x+12+i*(pw2+6);
    g.save(); if (!live) g.globalAlpha = .35;
    rr(g,bx,py,pw2,30,9,on?A(tint,.26):'rgba(255,255,255,.07)');
    rr(g,bx+10,py+7.5,26,15,7.5,on?tint:'rgba(255,255,255,.22)');ci(g,on?bx+28.5:bx+17.5,py+15,5.5,'#fff');
    T(g,text,bx+44,py+15.5,12.5,INK,'left',600);
    g.restore();
    if (live) hits.push({x:bx,y:py,w:pw2,h:30,fn:action});
  };
  pill(0,'Dynamic',dynamic,canMove,() => { setDyn(band,!band.dy); F.ver++; });
  pill(1,'Spectral',spectral,canMove,() => {
    band.sp = +!(band.sp && band.dy);
    setDyn(band,true);
    if (!band.sp) band.rs = 0;
    F.ver++;
  });
  {
    const bx = x+12+2*(pw2+6);
    rr(g,bx,py,pw2,30,9,'rgba(255,255,255,.07)');T(g,PLN[band.pl],bx+pw2/2-6,py+15.5,12.5,INK,'center',600);pl(g,2,(_,i)=>[bx+pw2-17+i*3.5,py+13+(i===1?3:0)],DIM,1.4);
    hits.push({x:bx,y:py,w:pw2,h:30,ns:true,fn:() => { F.menu = {x:bx, y:py+32, w:150, cols:[pick(PLN,band.pl,i => { band.pl = i; F.ver++; },'Stereo placement')]}; }});
  }
  g.restore();
}
// Right-click, Control-click or a two-finger tap (dbface_host.js) on a band's node or on its card:
// the band's menu, with its stereo placement first. Face units in; false when nothing is there.
const PLN=['Stereo','Left','Right','Mid','Side'];
function bandMenu(F,qx,qy) {
  const E=F.E, plot=F.items&&F.items.find(item=>item.fn===DISP), G=F.lastG;
  if(!plot||!G)return false;
  const r=F.hudRect, onCard=r&&qx>=r.x&&qx<=r.x+r.w&&qy>=r.y&&qy<=r.y+r.h;
  const i=onCard?E.sel:hit(F,qx-plot.x-6,qy-plot.y-(plot.ty||6),G);
  const b=E.bands[i];
  if(!b)return false;
  if(!onCard){E.sel=i;E.multi=[];}
  const items=[...pick(PLN,b.pl,k=>{b.pl=k;F.ver++},'Band '+(i+1)+' placement'),
    {h:'Band '+(i+1)},
    {t:b.on?'Turn off':'Turn on',fn:()=>{b.on=+!b.on;F.ver++}},
    ...(G_(b.sh)?[{t:b.dy?'Dynamic: on':'Dynamic: off',on:!!b.dy,fn:()=>{setDyn(b,!b.dy);if(b.dy)E.hx=1;F.ver++}},
      {t:b.dy&&b.sp?'Spectral: on':'Spectral: off',on:!!(b.dy&&b.sp),fn:()=>{b.sp=+!(b.sp&&b.dy);setDyn(b,true);if(b.sp)E.hx=1;else b.rs=0;F.ver++}}]:[]),
    ...(G_(b.sh)&&b.dy?pick(['Band','Free'],b.tf?1:0,k=>{b.tf=k;F.ver++},'Band '+(i+1)+' trigger'):[]),
    {t:'Delete band',fn:()=>{E.bands.splice(i,1);E.sel=-1;E.multi=[];F.ver++}}];
  F.menu={x:qx,y:qy+8,w:190,cols:[items]};F.ver++;
  return true;
}
const matchBar=(g,F,x,y,w,h)=>{const E=F.E,ms=['Sidechain',...OTH.map(o=>o+' (Prism EQ)')];lab(g,'Match to',x+14,y+12);mn(g,F,x+14,y+22,190,32,ms[E.mref],()=>[pick(ms,E.mref,i=>{E.mref=i;F.st.mf=0},'Reference')]);T(g,E.mref===0&&!E.sc?'no sidechain key yet':'play both to learn',x+14,y+68,11.5,DIM,'left',500);tk(g,F,x+216,y+22,94,32,E.mln?'Learning':'Learn',E.mln,()=>E.mln=+!E.mln,1,'#e0685a');lab(g,'Smooth',x+324,y+12);seg(g,F,x+324,y+22,214,32,SMO,E.msm,i=>E.msm=i);dial(g,F,'AMOUNT',x+544,y-8,88,h+10,'AMOUNT');dial(g,F,'BANDS',x+632,y-8,88,h+10,'BANDS');lab(g,'Put in',x+730,y+12);seg(g,F,x+730,y+22,212,32,['Free slots','Replace all'],E.mrep,i=>E.mrep=i);tk(g,F,x+954,y+22,118,32,'Apply',!!F.st.mt,()=>{if(!F.st.mt){say(F,'Press Learn first');return}const n=E.mrep?24:24-E.bands.length,f=fit(F.st.mt,Math.min(n,Math.round(F.g('BANDS'))));if(E.mrep)E.bands=[];f.forEach(b=>E.bands.push(b));E.sel=-1;E.match=0;E.mln=0;F.ver++;say(F,f.length+' bands matched')});tk(g,F,x+1082,y+22,w-1094,32,'Clear',0,()=>{F.st.mf=0;F.st.mt=null},1)};
sface('PRISM EQ',IC,SA,'24-band dynamic and spectral EQ','FREQ,10,30000,1000,Hz,L;GAIN,-36,36,0,dB;Q,0.1,40,0.707,,L;THRESH,-80,0,-30,dB;DYN RANGE,-30,30,0,dB;DENSITY,0,100,50,%;ATTACK,0,100,50,%;RELEASE,0,100,50,%;SCALE,0,200,100,%;OUTPUT,-24,24,0,dB;PAN,-100,100,0,;AMOUNT,0,200,100,%;BANDS,1,24,8,int',F=>{sync(F);const E=F.E;return C([1,Sc('',DISP,{ptr})],...(E.match?[[92,Pl('',null,{extra:matchBar})]]:[]),[30,Pl('',null,{extra:bottomBar})])},{E:fresh(),ver:0,fresh,bare:1,ctx:bandMenu,altWheel,hover,idea:'Everything the app’s Prism EQ does: 24 bands, dynamic, spectral and resonance modes, sidechain key, three phase modes, EQ Match, Sketch, Grab, piano and the other-instances view.'})}

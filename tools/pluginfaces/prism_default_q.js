// Exercise the retired canvas's actual add/drag handlers without a browser or rendering backend.
// Its approved sample presets and curve-fit values must not inherit the manual-add default.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(process.argv[2], 'dbface_f7.js'), 'utf8');
const end = source.lastIndexOf('}');
let t = 0;
const cl = (x, lo=0, hi=1) => Math.min(hi, Math.max(lo,x));
const uHz = u => 10 * Math.pow(3000, cl(u));
const hzU = f => Math.log(f/10) / Math.log(3000);
const context = vm.createContext({
  IC:'', SA:'', sface(){}, uHz, hzU, cl, performance:{now:()=>t}, __snap(){},
  S:{real:0}, pl(){}, ci(){}
});
vm.runInContext(source.slice(0,end) + '\n globalThis.test = { ptr, geo, fit, fresh, nb, add, drawPreview, mag, fr, N };\n' + source.slice(end), context);
const {ptr,geo,fit,fresh,nb,add,drawPreview,mag,fr,N} = context.test;
let passed = 0;
function check(condition, reason) { assert.ok(condition, reason); passed++; }
function state(bands=[], tool=0) {
  const E = fresh(); E.bands=bands; E.sel=-1; E.multi=[]; E.tool=tool;
  return {E,st:{}, ver:0,g:k=>100};
}
const W=720,H=420;
function at(f, gain, F) {
  const G=geo(F,W-12,H-12);
  return [G.x(f)+6,G.y(gain)+6,W,H];
}
function tap(F,pt) { ptr.down(F,...pt); ptr.up(F,...pt); t+=100; }
for(const f of [20,60,1000,12000,18000]) {
  const F=state(), pt=at(f,4,F);
  tap(F,pt); check(F.E.bands.length===0, 'single tap must not create band');
  tap(F,pt); check(F.E.bands.length===1 && F.E.bands[0].q===.75,'double tap defaults Q at '+f);
}
{
  const F=state([nb({f:100,g:1,q:2.5})]);
  F.st.tot = new Float32Array(N);
  const p=at(4000,0,F);
  ptr.down(F,...p);
  check(F.E.bands.length===2 && F.E.bands[1].q===.75,'curve drag creates Q .75');
  ptr.move(F,p[0]+3,p[1]-16,W,H); ptr.up(F,p[0]+3,p[1]-16,W,H);
  check(F.E.bands.length===2 && F.E.bands[1].q===.75 && F.E.bands[0].q===2.5,'curve drag keeps Q, preserving earlier band');
}
{
  const F=state([],2);
  F.st.post = new Float32Array(N).fill(-120);
  F.st.post[130]=-10;
  const p=at(fr[130],0,F);
  ptr.down(F,...p);
  check(F.E.bands.length===1 && F.E.bands[0].q===.75,'Grab peak starts Q .75');
}
{
  const F=state();
  check(add(F,{f:123,g:2})===0 && F.E.bands[0].q===.75, 'single manual factory');
  check(fresh().bands[0].q===.71 && fresh().bands[1].q===1.1,'unchanged demo preset');
  const target=Float32Array.from(fr, f=>mag(nb({f:1000,g:12,q:3.1}),12,f));
  const fitted=fit(target,1);
  check(fitted.length===1 && Math.abs(fitted[0].q-.75)>.1,'curve fit still estimates Q instead of taking manual default');
}
{
  const F=state(), G=geo(F,W-12,H-12);
  F.st.hv={x:G.x(1000),y:G.y(5)};
  let preview;
  context.pl=(_g,n,fn)=>{preview=Array.from({length:n+1},(_,i)=>fn(i/n,i)[1]);};
  context.ci=()=>{};
  drawPreview({setLineDash(){}},F,G);
  const expected=fr.map(f=>G.y(cl(mag({sh:0,f:1000,q:.75},5,f,0),-24,24)));
  check(preview.length===N && preview.every((v,i)=>Math.abs(v-expected[i])<1e-9),'hover curve uses same .75 Q');
}
console.log('PRISM manual add / preview defaults: '+passed+'/'+passed+' checks');

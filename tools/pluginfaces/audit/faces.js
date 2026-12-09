// Prints every approved face control: face, kind, label, lo, hi, number of choices (tab separated).
const fs=require('fs'),path=require('path'),vm=require('vm');
const dir=process.argv[2];const ctx={console:{error(){},log(){}},performance:{now:()=>0},document:{createElement:()=>({getContext:()=>null})},Math,Float32Array,Uint16Array,Array,Object,JSON,Proxy,Set,Map,String,Number,parseInt,isNaN};
ctx.window=ctx;vm.createContext(ctx);
for(const f of ['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8'])vm.runInContext(fs.readFileSync(path.join(dir,'dbface_'+f+'.js'),'utf8'),ctx,{filename:f});
/* the controls dbface_host.js adds or redirects (wire()): DETONATOR's steps get hidden controls of
   their parameters' names; TAPGRID's panel LEVEL, PAN, TONE and PITCH edit the picked tap's T<n> ones */
const host={DETONATOR:['FILTER','DRIVE','PAN','GATE'].flatMap(l=>Array.from({length:16},(_,i)=>`DETONATOR\tk\t${l} STEP ${i+1}\t${l==='PAN'?-100:0}\t100\t`)).join('\n')},proxied={TAPGRID:['LEVEL','PAN','TONE','PITCH'],'MULTI-TAP DESIGNER':['LEVEL','PAN','TONE','PITCH']};
const out=[];console.log=(...a)=>out.push(a.join(' '));
console.log(vm.runInContext(`FACES.flatMap(F=>F.P.map(p=>[F.name,p.k,p.l,p.lo??'',p.hi??'',p.o?p.o.length:''].join('\\t'))).join('\\n')`,ctx));
process.stdout.write(out.join('\n').split('\n').filter(r=>{const c=r.split('\t');return !(proxied[c[0]]||[]).includes(c[2])}).join('\n')+'\n'+Object.values(host).join('\n')+'\n');

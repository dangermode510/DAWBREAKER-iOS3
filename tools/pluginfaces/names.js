// Prints the approved faces' names, one a line, from the approved files (no browser needed).
const fs=require('fs'),path=require('path'),vm=require('vm');
const dir=process.argv[2];const ctx={console:{error(){},log(){}},performance:{now:()=>0},document:{createElement:()=>({getContext:()=>null})},Math,Float32Array,Uint16Array,Array,Object,JSON,Proxy,Set,Map,String,Number,parseInt,isNaN};
ctx.window=ctx;vm.createContext(ctx);
for(const f of ['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8'])vm.runInContext(fs.readFileSync(path.join(dir,'dbface_'+f+'.js'),'utf8'),ctx,{filename:f});
console.log(vm.runInContext('FACES.map(f=>f.name).join("\\n")',ctx));

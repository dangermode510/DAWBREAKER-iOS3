// Run production Canvas paint paths without a browser/GUI. The optional
// @napi-rs/canvas runtime supplies real rasterization, not just a context mock.
const vm=require('vm'),fs=require('fs'),path=require('path'),C=require('@napi-rs/canvas');
const dir=process.argv[2]||path.join(__dirname,'../../DAWBREAKER.swiftpm/Resources/PluginFaces');
const order=['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8','rebuilt','hud','host'];
function canvas(){const c=C.createCanvas(960,576);c.style={};c.addEventListener=()=>{};c.getBoundingClientRect=()=>({left:0,top:0,width:c.width,height:c.height,right:c.width,bottom:c.height});return c}
const main=canvas(), callbacks={}, frames=[], posts=[];
const env={console,Path2D:C.Path2D,DOMMatrix:C.DOMMatrix,Image:C.Image,
  CanvasRenderingContext2D:Object.getPrototypeOf(main.getContext('2d')).constructor,
  document:{createElement:canvas,getElementById:()=>main},innerWidth:960,innerHeight:576,devicePixelRatio:1,
  performance:{now:()=>12345},window:null,requestAnimationFrame:f=>(frames.push(f),frames.length),
  addEventListener:(n,f)=>{callbacks[n]=f},webkit:{messageHandlers:{dbface:{postMessage:m=>posts.push(m)}}},
  atob:s=>Buffer.from(s,'base64').toString('latin1'),btoa:s=>Buffer.from(s,'latin1').toString('base64')};
env.window=env;vm.createContext(env);
for(const f of order)vm.runInContext(fs.readFileSync(path.join(dir,'dbface_'+f+'.js'),'utf8'),env,{filename:f});
callbacks.DOMContentLoaded();
const names=vm.runInContext('FACES.map(f=>f.name).filter(n=>n!=="CONSOLE E")',env);
const frame=()=>{const todo=frames.splice(0);todo.forEach(f=>f());};
const sample=()=>{const d=main.getContext('2d').getImageData(0,0,main.width,main.height).data,a=[];for(let i=0;i<d.length;i+=2044)a.push(d[i],d[i+1],d[i+2],d[i+3]);return a};
const dist=(a,b)=>a.reduce((n,v,i)=>n+Math.abs(v-b[i]),0)/Math.max(1,a.length);
let ok=0;const failures=[];
for(const name of names){
  env.__dbf.theme(false);env.__dbf.open(name);frame();
  const params=()=>vm.runInContext('JSON.stringify(FACES.find(f=>f.name==='+JSON.stringify(name)+').n)',env),before=params(),normal=sample();
  posts.length=0;
  env.__dbf.theme(true);frame();
  const crayon=sample(),during=params();
  env.__dbf.theme(false);frame();
  const standard=sample(),after=params();
  const r={name,change:dist(normal,crayon),restore:dist(normal,standard),parameters:before===during&&before===after,errors:posts.filter(m=>m.t==='error')};
  if(r.change>5&&r.restore<4&&r.parameters&&!r.errors.length)ok++;
  else failures.push(r);
}
console.log(ok+' / '+names.length+' original Canvas face paths change only paint and restore');
if(failures.length){console.error(JSON.stringify(failures,null,2));process.exitCode=1}

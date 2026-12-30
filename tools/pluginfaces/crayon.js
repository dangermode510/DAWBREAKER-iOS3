// Optional Crayon Session paint must not change host control values, interaction
// objects or the original approved page when returning to the standard theme.
const { chromium } = require('playwright');
const fs = require('fs'), path = require('path');
const dir = process.argv[2] || path.join(__dirname,'../../DAWBREAKER.swiftpm/Resources/PluginFaces');
const order = ['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8','rebuilt','hud','host'];
const html = '<!doctype html><meta charset=utf-8><style>html,body{margin:0;width:100%;height:100%;overflow:hidden}canvas{position:absolute}</style><canvas id=fc></canvas><script>window.posts=[];window.webkit={messageHandlers:{dbface:{postMessage:m=>window.posts.push(m)}}}</script>' +
 order.map(n=>'<script>'+fs.readFileSync(path.join(dir,'dbface_'+n+'.js'),'utf8')+'</script>').join('');
(async()=>{
 const browser=await chromium.launch({headless:true,...(process.env.CHROMIUM_PATH ? {executablePath:process.env.CHROMIUM_PATH} : {}),args:['--no-sandbox']});
 const p=await browser.newPage({viewport:{width:960,height:576},deviceScaleFactor:1});
 const errors=[];p.on('pageerror',e=>errors.push(String(e)));
 await p.setContent(html);
 await p.waitForFunction(()=>window.posts.some(m=>m.t==='ready'));
 const names=await p.evaluate(()=>FACES.map(f=>f.name).filter(n=>n!=='CONSOLE E'));
 const failures=[];let changed=0,restored=0;
 for(const name of names){
  const r=await p.evaluate(async(name)=>{
    const frame=()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
    const px=()=>Array.from(document.getElementById('fc').getContext('2d').getImageData(12,12,1,1).data);
    const read=()=>{const c=document.getElementById('fc'),g=c.getContext('2d'),d=g.getImageData(0,0,c.width,c.height).data;const a=[];for(let i=0;i<d.length;i+=2044)a.push(d[i],d[i+1],d[i+2],d[i+3]);return a};
    const dist=(a,b)=>a.reduce((n,v,i)=>n+Math.abs(v-b[i]),0)/Math.max(1,a.length);
    __dbf.theme(false);__dbf.open(name);await frame();
    const f=FACES.find(x=>x.name===name), before=JSON.stringify(f.n), normal=read();
    __dbf.theme(true);await frame();
    const crayon=read(), after=JSON.stringify(f.n);
    __dbf.theme(false);await frame();const standard=read();
    return {changed:dist(normal,crayon),restored:dist(normal,standard),parameters:before===after&&before===JSON.stringify(f.n),errors:posts.filter(m=>m.t==='error').splice(0)};
  },name);
  if(r.changed>5)changed++;
  if(r.restored<4)restored++;
  if(r.changed<5||r.restored>=4||!r.parameters||r.errors.length)failures.push([name,r]);
 }
 console.log(names.length+' faces; '+changed+' crayon paint changes; '+restored+' standard restores');
 if(errors.length||failures.length){console.error(JSON.stringify({errors,failures},null,2));process.exitCode=1}
 await browser.close();
})().catch(e=>{console.error(e);process.exit(1)});

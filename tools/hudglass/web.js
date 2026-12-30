// Exercise the actual web HUD paint at 1x, scaled and translated, with the
// accessibility solid fallback. Usage: node tools/hudglass/web.js
const {chromium}=require('playwright');
const path=require('path');
(async()=>{
 const b=await chromium.launch(process.env.CHROMIUM_PATH?{executablePath:process.env.CHROMIUM_PATH}:{});
 try{
 const p=await b.newPage();
 await p.setContent('<canvas width="800" height="400" id="probe"></canvas>');
 for (const f of ['engine','f1','f2','f3','sp','f4','f5','f6','f7','f8','rebuilt','hud']) await p.addScriptTag({path:path.resolve('DAWBREAKER.swiftpm/Resources/PluginFaces/dbface_'+f+'.js')});
 const result=await p.evaluate(()=>{
  const c=document.getElementById('probe'),g=c.getContext('2d');
  const assert=(v,m)=>{if(!v)throw Error(m)};
  const pixel=(x,y)=>[...g.getImageData(x,y,1,1).data];
  const sw=window.matchMedia; let checks=0;
  const test=(v,m)=>{assert(v,m);checks++};
  for(const scale of [1,1.5,2])for(const solid of [false,true]){
   g.setTransform(1,0,0,1,0,0);g.fillStyle='#fff';g.fillRect(0,0,c.width,c.height);
   for(let x=0;x<c.width;x+=2){g.fillStyle='#000';g.fillRect(x,0,1,c.height)}
   const outside=pixel(4,4);window.matchMedia=()=>({matches:solid});
   g.setTransform(scale,0,0,scale,50,20);
   hudGlass(g,20,20,300,125,{a:'#00aaff'});
   test(pixel(4,4).join()===outside.join(),'backdrop beyond HUD unchanged');
   const gray=[];
   for(let x=120;x<Math.floor(250*scale);x++){
    const [r,b,z,a]=pixel(x,95);
    test(r===b&&b===z&&a===255,'neutral RGB and opaque final composite');
    test(solid?r===31:r>=27&&r<=54,'bounded neutral charcoal over black/white');
    gray.push(r)
   }
   const variation=gray.slice(1).reduce((s,v,i)=>s+Math.abs(v-gray[i]),0)/(gray.length-1);
   test(variation<10,'backdrop frost softens alternating high contrast pixel edges');
  }
  window.matchMedia=sw;
  test(hudFrost.canvas.width===64&&hudFrost.canvas.height===32,'bounded reusable surface');
  return checks;
 });
 console.log('HUD web material: '+result+' checks passed');
 }finally{await b.close()}
})().catch(e=>{console.error(e);process.exit(1)});

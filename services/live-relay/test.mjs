import test from "node:test";
import assert from "node:assert/strict";
import worker,{LiveAdmission,LiveRoom} from "./worker.mjs";

class Storage {
  map = new Map(); alarm = null; alarmWrites = 0;
  async get(k){return structuredClone(this.map.get(k));}
  async put(k,v){this.map.set(k,structuredClone(v));}
  async delete(k){this.map.delete(k);}
  async getAlarm(){return this.alarm;}
  async setAlarm(v){this.alarm=v;this.alarmWrites++;}
}
class Socket {
  readyState=1; sent=[]; attachment=null; bufferedAmount=0;
  serializeAttachment(a){this.attachment=structuredClone(a);}
  deserializeAttachment(){return structuredClone(this.attachment);}
  send(v){this.sent.push(v);}
  close(){this.readyState=3;}
}
class Context {
  storage=new Storage(); sockets=[];
  getWebSockets(){return this.sockets;}
  acceptWebSocket(s){this.sockets.push(s);}
  async blockConcurrencyWhile(fn){return fn();}
}
globalThis.WebSocketPair=class {0=new Socket();1=new Socket();};
const NativeResponse=globalThis.Response;
globalThis.Response=class extends NativeResponse {
  constructor(body,options={}){if(options.status===101){super(null,{status:200});Object.defineProperty(this,"status",{value:101});this.webSocket=options.webSocket;}else super(body,options);}
};
const token = n=>Buffer.alloc(32,n).toString("base64url");
const roomID=()=>crypto.randomUUID().toUpperCase();
const req = (role)=>new Request("https://internal/"+role,{headers:{Upgrade:"websocket"}});
const control=(type,extra={})=>JSON.stringify({type,...extra});
const binary=(kind=0,n=30)=>{const data=new Uint8Array(n);data[0]=1;data[1]=kind;return data.buffer;};
async function add(room,ctx,role,key){
  const r=await room.fetch(req(role));assert.equal(r.status,101);
  const ws=ctx.sockets.at(-1);await room.webSocketMessage(ws,control("auth",{token:key}));return ws;
}
const last=(ws)=>JSON.parse(ws.sent.filter(item=>typeof item==="string").at(-1));
async function gate(g,p){return g.fetch(new Request("https://internal/admit",{method:"POST",body:JSON.stringify({valid:true,...p})}));}

test("admission rejects arbitrary guest / unprovisioned host before room allocation and caps creation",async()=>{
  const ctx=new Context(), gateDO=new LiveAdmission(ctx), bucket="a".repeat(64), id=roomID();
  assert.equal((await gate(gateDO,{room:id,role:"guest",bucket,authorized:false})).status,404);
  assert.equal((await gate(gateDO,{room:id,role:"host",bucket,authorized:false})).status,403);
  assert.equal((await gate(gateDO,{room:id,role:"host",bucket,authorized:true})).status,200);
  assert.equal((await gate(gateDO,{room:id,role:"guest",bucket,authorized:false})).status,200);
  for(let i=0;i<3;i++)assert.equal((await gate(gateDO,{room:roomID(),role:"host",bucket,authorized:true})).status,200);
  assert.equal((await gate(gateDO,{room:roomID(),role:"host",bucket,authorized:true})).status,429);
  for(let i=0;i<30;i++) await gate(gateDO,{room:id,role:"guest",bucket,authorized:false});
  assert.equal((await gate(gateDO,{room:id,role:"guest",bucket,authorized:false})).status,429);
});
test("fixed worker route does not forward authorization/IP and refuses arbitrary/invalid endpoints",async()=>{
  let admitted=0, allocated=0;
  const admission=new LiveAdmission(new Context()), roomsCtx=new Context(), room=new LiveRoom(roomsCtx);
  const env={LIVE_HOST_ACCESS:token(4),LIVE_ADMISSION_PEPPER:token(3),
    ADMISSION:{idFromName:n=>n,get:()=>({fetch:async(url,options)=>{admitted++;return admission.fetch(new Request(url,options));}})},
    ROOMS:{idFromName:n=>n,get:()=>({fetch:async(url,options)=>{allocated++;assert.equal(options.headers.Authorization,undefined);assert.equal(options.headers["CF-Connecting-IP"],undefined);return room.fetch(new Request(url,options));}})}};
  const id=roomID(), headers={Upgrade:"websocket","CF-Connecting-IP":"192.0.2.1"};
  assert.equal((await worker.fetch(new Request("https://example.invalid/v1/room/"+id+"/guest",{headers}),env)).status,404);
  assert.equal(allocated,0);
  assert.equal((await worker.fetch(new Request("https://example.invalid/v1/room/"+id+"/host",{headers}),env)).status,403);
  assert.equal(allocated,0);
  assert.equal((await worker.fetch(new Request("https://example.invalid/v1/room/"+id+"/host?secret=x",{headers}),env)).status,404);
  assert.equal(admitted,3);
  assert.equal((await worker.fetch(new Request("https://example.invalid/v1/room/"+id+"/host",{headers:{...headers,Authorization:"Bearer "+token(4)}}),env)).status,101);
  assert.equal(allocated,1);
});
test("two slots, opaque forwarding, exact candidate promotion, no ciphertext before approval, no payload storage",async()=>{
  const ctx=new Context();let room=new LiveRoom(ctx);
  assert.equal((await room.fetch(req("guest"))).status,404);
  let host=await add(room,ctx,"host",token(1)), guest=await add(room,ctx,"guest",token(2));
  assert.equal((await room.fetch(req("guest"))).status,409);
  assert.equal(last(host).type,"peer");let candidate=last(host).candidate;
  const handshake=binary(0);
  await room.webSocketMessage(host,handshake);assert.equal(guest.sent.at(-1),handshake);assert.notEqual(host.sent.at(-1),handshake);
  await room.webSocketMessage(guest,handshake);assert.equal(host.sent.at(-1),handshake);
  // Rehydrate actual class from persisted storage/attachments (not CF runtime sleep itself).
  room=new LiveRoom(ctx);
  await room.webSocketMessage(host,control("promote",{candidate}));
  assert.equal(guest.deserializeAttachment().promoted,true);
  assert.equal(typeof (await ctx.storage.get("room")).guestHash,"string");
  const frame=binary(3);
  await room.webSocketMessage(host,frame);assert.equal(guest.sent.at(-1),frame);
  assert.deepEqual(Object.keys(await ctx.storage.get("room")).sort(),["expiry","guestHash","hostHash","revoked"]);
  await room.webSocketMessage(host,control("revoke"));
  assert.equal(host.readyState,3);assert.equal(guest.readyState,3);
  assert.equal((await room.fetch(req("guest"))).status,403);
});
test("pre-approval ciphertext rejected; malformed or stale promotion cannot claim guest",async()=>{
  let ctx=new Context(),room=new LiveRoom(ctx),host=await add(room,ctx,"host",token(1)),guest=await add(room,ctx,"guest",token(2));
  await room.webSocketMessage(guest,binary(3));assert.equal(guest.readyState,3);
  assert.equal((await ctx.storage.get("room")).guestHash,null);
  guest=await add(room,ctx,"guest",token(2));
  await room.webSocketMessage(host,control("promote",{candidate:crypto.randomUUID()}));assert.equal(host.readyState,3);
  assert.equal((await ctx.storage.get("room")).guestHash,null);
});
test("credential pin across reconnect; expiry and slow-reader/flood limits",async()=>{
  const ctx=new Context(),room=new LiveRoom(ctx);let host=await add(room,ctx,"host",token(1)), guest=await add(room,ctx,"guest",token(2));
  await room.webSocketMessage(host,control("promote",{candidate:last(host).candidate}));
  guest.close();await room.webSocketClose(guest);assert.equal(last(host).type,"left");
  guest=await add(room,ctx,"guest",token(5));assert.equal(guest.readyState,3);
  guest=await add(room,ctx,"guest",token(2));assert.equal(guest.deserializeAttachment().promoted,true);
  guest.bufferedAmount=3_000_000;await room.webSocketMessage(host,binary(3));assert.equal(host.readyState,3);assert.equal(guest.readyState,3);
  host=await add(room,ctx,"host",token(1));assert.equal(host.deserializeAttachment().authed,true);
  for(let i=0;i<65;i++)await room.webSocketMessage(host,control("keepalive"));
  assert.equal(host.readyState,3);
  host=await add(room,ctx,"host",token(1));guest=await add(room,ctx,"guest",token(2));
  const state=await ctx.storage.get("room");state.expiry=Date.now()-1;await ctx.storage.put("room",state);
  await room.alarm();assert.equal(host.readyState,3);assert.equal(guest.readyState,3);
});
test("preauth timeout and oversize frames",async()=>{
  const ctx=new Context(),room=new LiveRoom(ctx);
  assert.equal((await room.fetch(req("host"))).status,101);
  let host=ctx.sockets.at(-1), a=host.deserializeAttachment();a.deadline=Date.now()-1;host.serializeAttachment(a);
  await room.alarm();assert.equal(host.readyState,3);
  host=await add(room,ctx,"host",token(1));await room.webSocketMessage(host,"x".repeat(2049));assert.equal(host.readyState,3);
  host=await add(room,ctx,"host",token(1));await room.webSocketMessage(host,binary(0,1_000_129));assert.equal(host.readyState,3);
});

test("stale departed socket cannot send left for freshly paired endpoints",async()=>{
  const ctx=new Context(),room=new LiveRoom(ctx);
  let oldHost=await add(room,ctx,"host",token(1)),oldGuest=await add(room,ctx,"guest",token(2));
  const oldPair=last(oldHost).candidate;
  await room.webSocketMessage(oldHost,control("promote",{candidate:oldPair}));
  oldHost.close();oldGuest.close();
  let host=await add(room,ctx,"host",token(1)),guest=await add(room,ctx,"guest",token(2));
  const newPair=last(host).candidate;
  assert.notEqual(newPair,oldPair);
  const h=host.sent.length,g=guest.sent.length;
  await room.webSocketClose(oldHost);await room.webSocketClose(oldGuest);
  await room.webSocketMessage(oldHost,control("revoke"));
  await room.webSocketMessage(oldHost,control("auth",{token:token(7)}));
  await room.webSocketMessage(oldHost,binary(3));
  assert.equal((await ctx.storage.get("room")).revoked,false);
  assert.equal(host.sent.length,h);assert.equal(guest.sent.length,g);
  await room.webSocketMessage(host,binary(3));assert.equal(guest.readyState,1);
});
test("invalid route/upgrade remains charged and never allocates room", async()=>{
  const ctx=new Context(),g=new LiveAdmission(ctx);
  let count=0;
  const env={LIVE_HOST_ACCESS:token(4),LIVE_ADMISSION_PEPPER:token(3),
    ADMISSION:{idFromName:n=>n,get:()=>({fetch:async(url,options)=>g.fetch(new Request(url,options))})},
    ROOMS:{idFromName:n=>n,get:()=>{count++;throw Error("room allocated");}}};
  let r;
  for(let i=0;i<31;i++)r=await worker.fetch(new Request("https://example.invalid/nonsense",{headers:{"CF-Connecting-IP":"192.0.2.2"}}),env);
  assert.equal(r.status,429);assert.equal(count,0);
});

test("packet activity preserves earlier alarms instead of writing on every schedule",async()=>{
  const ctx=new Context(), room=new LiveRoom(ctx), now=1000;
  const socket=new Socket();ctx.sockets.push(socket);
  const base={role:"host",authed:true,last:now,deadline:now+5000};
  socket.serializeAttachment(base);
  await room.schedule(now,{expiry:now+9999999});
  const original=ctx.storage.alarm;
  for(let i=1;i<=1000;i++){
    socket.serializeAttachment({...base,last:now+i});
    await room.schedule(now+i,{expiry:now+9999999});
  }
  assert.equal(ctx.storage.alarm,original);
  assert.equal(ctx.storage.alarmWrites,1);
  // A newly unauthenticated connection's earlier deadline still takes priority.
  const newcomer=new Socket();ctx.sockets.push(newcomer);
  newcomer.serializeAttachment({role:"guest",authed:false,deadline:now+2000});
  await room.schedule(now+1000,{expiry:now+9999999});
  assert.equal(ctx.storage.alarm,now+2000);
  assert.equal(ctx.storage.alarmWrites,2);
  ctx.sockets.pop();
  await room.schedule(now+2000,{expiry:now+9999999});
  assert.ok(ctx.storage.alarm>now+2000);
  assert.equal(ctx.storage.alarmWrites,3);
});

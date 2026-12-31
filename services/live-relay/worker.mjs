// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// This relay forwards opaque bounded ciphertext. No payload storage/logging, no public room list.
const ROOM = /^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$/;
const TOKEN = /^[A-Za-z0-9_-]{43}$/;
const ms = { minute: 60_000, room: 14_400_000, candidate: 60_000, auth: 10_000, idle: 35_000 };
const MAX_BYTES = 1_000_128;
const utf8 = new TextEncoder();
const json = (data, code = 200) => new Response(JSON.stringify(data), { status: code, headers: { "content-type": "application/json", "cache-control": "no-store" } });
const deny = (code = 403) => new Response("LIVE unavailable", { status: code, headers: { "cache-control": "no-store" } });
const validToken = t => typeof t === "string" && TOKEN.test(t) && "AEIMQUYcgkosw048".includes(t.slice(-1));
async function digest(s) { return [...new Uint8Array(await crypto.subtle.digest("SHA-256", utf8.encode(s)))].map(x => x.toString(16).padStart(2,"0")).join(""); }
function equal(a,b) {
  if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length) return false;
  let d = 0; for (let i=0;i<a.length;i++) d |= a.charCodeAt(i)^b.charCodeAt(i); return d === 0;
}
async function ipBucket(ip, pepper) {
  const key = await crypto.subtle.importKey("raw", utf8.encode(pepper), {name:"HMAC",hash:"SHA-256"}, false, ["sign"]);
  return [...new Uint8Array(await crypto.subtle.sign("HMAC", key, utf8.encode(ip)))].map(x=>x.toString(16).padStart(2,"0")).join("");
}
const boundedJSON = (text, limit=2048) => {
  if (typeof text !== "string" || utf8.encode(text).length > limit) return null;
  try { const j = JSON.parse(text); return j && typeof j === "object" && !Array.isArray(j) ? j : null; } catch { return null; }
};

export default {
  async fetch(req, env) {
    // Always generic rejection. No URL query credentials, logs or external endpoints.
    const url = new URL(req.url);
    const path = url.pathname.split("/");
    if (!validToken(env.LIVE_HOST_ACCESS) || !validToken(env.LIVE_ADMISSION_PEPPER)) return deny(503);
    const valid = !url.search && path.length === 5 && path[1]==="v1" && path[2]==="room" &&
        ROOM.test(path[3]) && ["host","guest"].includes(path[4]) && req.method === "GET" &&
        req.headers.get("Upgrade")?.toLowerCase() === "websocket";
    const room = valid ? path[3] : "", role = valid ? path[4] : "";
    const ip = req.headers.get("CF-Connecting-IP");
    // Invalid traffic shares the admission budget too; unknown IP is one fail-closed bucket.
    const knownIP = !!ip && ip.length <= 64;
    const bucket = await ipBucket(knownIP ? ip : "unknown-edge", env.LIVE_ADMISSION_PEPPER);
    const bearer = req.headers.get("Authorization") ?? "";
    const authorized = role==="host" && bearer.length===50 && equal(bearer,"Bearer "+env.LIVE_HOST_ACCESS);
    const admission = env.ADMISSION.get(env.ADMISSION.idFromName("live-proof-admission-v1"));
    const check = await admission.fetch("https://internal/admit", {method:"POST",
      body:JSON.stringify({room, role, bucket, authorized, valid:valid&&knownIP})});
    if (!check.ok) return deny(check.status);
    // Strip credentials, IP metadata and untrusted headers before forwarding to room.
    const stub = env.ROOMS.get(env.ROOMS.idFromName(room));
    return stub.fetch("https://internal/" + role, {headers:{"Upgrade":"websocket"}});
  }
};

// Bounded singleton admission state: checks unknown rooms before room-object allocation.
// DO/Worker invocation quota remains an operator availability boundary, not a DDoS promise.
export class LiveAdmission {
  constructor(ctx) { this.ctx=ctx; }
  async fetch(req) {
    if (req.method!=="POST" || new URL(req.url).pathname!=="/admit") return deny(404);
    const p=boundedJSON(await req.text(),512);
    if (!p || !/^[0-9a-f]{64}$/.test(p.bucket)) return deny();
    return this.ctx.blockConcurrencyWhile(async()=>{
      const now=Date.now();
      const s=await this.ctx.storage.get("gate") ?? {rooms:{}, ips:{}, global:{at:now,n:0}};
      for(const [k,v] of Object.entries(s.rooms)) if(v<=now) delete s.rooms[k];
      for(const [k,v] of Object.entries(s.ips)) if(now-v.createdAt>=10*ms.minute) delete s.ips[k];
      if(now-s.global.at>=ms.minute) s.global={at:now,n:0};
      if(s.global.n>=120) return deny(429);
      s.global.n++;
      let ip=s.ips[p.bucket];
      if(!ip) {
        if(Object.keys(s.ips).length>=1200) { await this.ctx.storage.put("gate",s); return deny(429); }
        ip=s.ips[p.bucket]={at:now,n:0,createdAt:now,created:0};
      }
      if(now-ip.at>=ms.minute){ip.at=now;ip.n=0;}
      ip.n++;
      let status=200;
      if(ip.n>30) status=429;
      else if(p.valid!==true||!ROOM.test(p.room)||!["host","guest"].includes(p.role)) status=404;
      else if(p.role==="host" && p.authorized!==true) status=403;
      else if(!s.rooms[p.room]) {
        if(p.role!=="host") status=404;
        else if(ip.created>=4 || Object.keys(s.rooms).length>=16) status=429;
        else {ip.created++; s.rooms[p.room]=now+ms.room;}
      }
      await this.ctx.storage.put("gate",s);
      if(Object.keys(s.rooms).length || Object.keys(s.ips).length) await this.ctx.storage.setAlarm(now+10*ms.minute);
      return status===200 ? json({ok:true}) : deny(status);
    });
  }
  async alarm(){
    const now=Date.now(), s=await this.ctx.storage.get("gate"); if(!s)return;
    for(const [k,v] of Object.entries(s.rooms)) if(v<=now) delete s.rooms[k];
    for(const [k,v] of Object.entries(s.ips)) if(now-v.createdAt>=10*ms.minute) delete s.ips[k];
    if(Object.keys(s.rooms).length || Object.keys(s.ips).length) {
      await this.ctx.storage.put("gate",s); await this.ctx.storage.setAlarm(now+10*ms.minute);
    } else await this.ctx.storage.delete("gate");
  }
}

export class LiveRoom {
  constructor(ctx) { this.ctx=ctx; }
  peers(){ return this.ctx.getWebSockets().map(ws=>({ws,a:ws.deserializeAttachment()})).filter(x=>x.a && x.ws.readyState===1); }
  async state(){
    return await this.ctx.storage.get("room");
  }
  emit(ws,type,candidate){ try {ws.send(JSON.stringify(candidate?{type,candidate}:{type}));return true;}catch{return false;} }
  close(ws,reason="closed"){try{ws.close(1008,reason);}catch{}}
  async schedule(now,s){
    const due = [s?.expiry??(now+ms.auth),...this.peers().map(({a})=>!a.authed?a.deadline:
      Math.min(a.last+ms.idle,a.role==="guest"&&!a.promoted?a.deadline:Number.MAX_SAFE_INTEGER))];
    // A previously scheduled earlier alarm is safe: it reevaluates current peer deadlines.
    // Avoid a durable write for every forwarded MIDI edit, transport or keepalive packet.
    const next=Math.max(now+100,Math.min(...due)), prior=await this.ctx.storage.getAlarm();
    if(prior===null || prior<=now || next<prior) await this.ctx.storage.setAlarm(next);
  }
  async fetch(req) {
    const role=new URL(req.url).pathname.slice(1);
    if(!["host","guest"].includes(role)||req.headers.get("Upgrade")?.toLowerCase()!=="websocket")return deny(404);
    const now=Date.now(), s=await this.state();
    if(s && (s.revoked || s.expiry<=now))return deny();
    if(role==="guest" && !s?.hostHash)return deny(404);
    if(this.peers().some(x=>x.a.role===role)||this.peers().length>=2)return deny(409);
    const pair = new WebSocketPair(), [client, server]=Object.values(pair);
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({role, id:crypto.randomUUID(), authed:false, promoted:false,
      deadline:now+ms.auth,last:now,window:now,frames:0,bytes:0});
    await this.schedule(now,s);
    return new Response(null,{status:101,webSocket:client});
  }
  isCurrent(ws,a){
    if(ws.readyState!==1||!a)return false;
    const slots=this.peers().filter(p=>p.a.role===a.role);
    return slots.length===1&&slots[0].ws===ws&&slots[0].a.id===a.id;
  }
  async webSocketMessage(ws,message){
    const a=ws.deserializeAttachment(); if(!this.isCurrent(ws,a))return;
    const now=Date.now(), n=typeof message==="string"?utf8.encode(message).length:message.byteLength;
    if(now-a.window>=1000){a.window=now;a.frames=0;a.bytes=0;}
    a.frames++;a.bytes+=n;
    if(n>MAX_BYTES||a.frames>64||a.bytes>2_097_152)return this.close(ws,"rate limit");
    a.last=now; ws.serializeAttachment(a);
    // Async credential hashing and updates are serialized against other admission/approval actions.
    await this.ctx.blockConcurrencyWhile(async()=>{
      if(!this.isCurrent(ws,a))return;
      let s=await this.state();
      if(!this.isCurrent(ws,a))return;
      if(s && (s.revoked||s.expiry<=now)){this.emit(ws,"expired");return this.close(ws);}
      if(!a.authed){
        const c=boundedJSON(message);
        if(now>a.deadline||!c||c.type!=="auth"||!validToken(c.token))return this.close(ws,"authentication");
        const hash=await digest(c.token);
        if(!this.isCurrent(ws,a))return;
        if(a.role==="host"){
          if(!s) {s={hostHash:hash,guestHash:null,expiry:now+ms.room,revoked:false};await this.ctx.storage.put("room",s);}
          else if(!equal(s.hostHash,hash))return this.close(ws,"authentication");
          a.promoted=true;
        }else{
          if(!s?.hostHash|| (s.guestHash && !equal(s.guestHash,hash)))return this.close(ws,"authentication");
          a.promoted=!!s.guestHash; a.tokenHash=hash;
          a.deadline=now+ms.candidate;
        }
        a.authed=true; ws.serializeAttachment(a); this.emit(ws,"authenticated");
        const other=this.peers().find(x=>x.ws!==ws&&x.a.authed);
        if(other){
          const pair=crypto.randomUUID();
          a.pair=pair;a.peerID=other.a.id;other.a.pair=pair;other.a.peerID=a.id;
          ws.serializeAttachment(a);other.ws.serializeAttachment(other.a);
          if(!this.emit(ws,"peer",pair)||!this.emit(other.ws,"peer",pair)){
            this.close(ws);this.close(other.ws);
          }
        }
        await this.schedule(now,s); return;
      }
      if(!s||(!a.promoted&&a.deadline<=now))return this.close(ws,"expired");
      if(typeof message==="string"){
        const c=boundedJSON(message);
        if(!c)return this.close(ws,"control");
        if(c.type==="keepalive"){await this.schedule(now,s);return;}
        if(a.role!=="host")return this.close(ws,"control");
        const other=this.peers().find(x=>x.ws!==ws&&x.a.role==="guest"&&x.a.authed&&x.a.id===a.peerID&&x.a.pair===a.pair&&x.a.peerID===a.id);
        if(c.type==="revoke"){
          s.revoked=true;await this.ctx.storage.put("room",s);
          for(const p of this.peers()){this.emit(p.ws,"revoked");this.close(p.ws);}
        }else if(c.type==="promote"&&other&&!other.a.promoted&&c.candidate===a.pair&&now<other.a.deadline&&!s.guestHash){
          s.guestHash=other.a.tokenHash;other.a.promoted=true;
          other.ws.serializeAttachment(other.a);await this.ctx.storage.put("room",s);
        }else if(c.type==="reject"&&other&&!other.a.promoted&&c.candidate===a.pair){
          this.emit(other.ws,"rejected");this.close(other.ws);
        }else return this.close(ws,"control");
      } else {
        const other=this.peers().find(x=>x.ws!==ws&&x.a.authed&&x.a.id===a.peerID&&x.a.pair===a.pair&&x.a.peerID===a.id);
        const raw=new Uint8Array(message), clearHandshake=raw[0]===1&&raw[1]===0;
        if(!other)return this.close(ws,"peer unavailable");
        const guest=a.role==="guest"?a:other.a;
        if(clearHandshake ? n>4096 : (!guest.promoted||raw[0]!==1||raw[1]!==3||n<28))return this.close(ws,"phase");
        try{if(typeof other.ws.bufferedAmount==="number"&&other.ws.bufferedAmount>2_097_152)throw Error("backpressure");other.ws.send(message);}catch{this.close(other.ws);this.close(ws);}
      }
      await this.schedule(now,s);
    });
  }
  async webSocketClose(ws){
    const a=ws.deserializeAttachment();if(!a)return;
    const other=this.peers().find(x=>x.ws!==ws&&x.a.authed&&x.a.id===a.peerID&&x.a.pair===a.pair&&x.a.peerID===a.id);
    if(a.authed&&other&&a.pair){
      this.emit(other.ws,"left",a.pair);
      other.a.pair=null;other.a.peerID=null;other.ws.serializeAttachment(other.a);
    }
    await this.schedule(Date.now(),await this.state());
  }
  async webSocketError(ws){this.close(ws);await this.webSocketClose(ws);}
  async alarm(){
    const now=Date.now(),s=await this.state();
    if(s&&now>=s.expiry){for(const p of this.peers()){this.emit(p.ws,"expired");this.close(p.ws);}await this.ctx.storage.delete("room");return;}
    for(const {ws,a} of this.peers()) if((!a.authed||a.role==="guest"&&!a.promoted)&&now>=a.deadline||now-a.last>=ms.idle){this.close(ws,"expired");}
    if(this.peers().length||s)await this.schedule(now,s);
  }
}

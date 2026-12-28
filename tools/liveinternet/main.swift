import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
var passed=0, failed=0
func check(_ value: Bool,_ title: String){
    if value {passed+=1}else{failed+=1; print("FAIL: "+title)}
}
func expectThrow(_ title: String,_ action: () throws -> Void){
    do {try action();check(false,title)}catch{check(true,title)}
}
do {
    let endpoint=URL(string:"wss://example.test")!, deployment=LiveInternetFormat.deployment(endpoint)
    let identity=LiveInternetIdentity(), secret=Data(repeating:0x61,count:32), room=UUID(uuidString:"DEADBEEF-1111-4222-8333-444444444444")!
    let invite=LiveInternetInvite(room:room,host:identity.publicKey,secret:secret,expiry:1000,deployment:deployment)
    check(try LiveInternetInvite.decode(invite.encoded,deployment:deployment,now:401)==invite,"Canonical invite roundtrip")
    var oldInvite = LiveInternetFormat.unb64(invite.encoded, count: LiveInternetInvite.size)!
    oldInvite[4] = 1
    expectThrow("Older wire invite cannot discard native note data") { _ = try LiveInternetInvite.decode(LiveInternetFormat.b64(oldInvite), deployment: deployment, now: 401) }

    expectThrow("Expired invite"){_ = try LiveInternetInvite.decode(invite.encoded,deployment:deployment,now:1000)}
    expectThrow("Future invite"){_ = try LiveInternetInvite.decode(invite.encoded,deployment:deployment,now:399)}
    expectThrow("Different deployment"){_ = try LiveInternetInvite.decode(invite.encoded,deployment:Data(repeating:2,count:32),now:401)}
    expectThrow("Malformed base64"){_ = try LiveInternetInvite.decode(invite.encoded+"=",deployment:deployment,now:401)}
    check(LiveInternetFormat.endpoint("https://example.test")==nil && LiveInternetFormat.endpoint("wss://example.test/path")==nil &&
          LiveInternetFormat.endpoint("wss://name@example.test")==nil && LiveInternetFormat.endpoint("wss://example.test?x=1")==nil,"Endpoint restricted")
    let host=LiveInternetIdentity(), guest=LiveInternetIdentity()
    let hx=Curve25519.KeyAgreement.PrivateKey(), gx=Curve25519.KeyAgreement.PrivateKey()
    let t=LiveInternetTranscript(reconnect:false,deployment:deployment,room:room,hostID:host.publicKey,guestID:guest.publicKey,
      hostExchange:hx.publicKey.rawRepresentation,guestExchange:gx.publicKey.rawRepresentation,
      hostNonce:Data(repeating:4,count:32),guestNonce:Data(repeating:8,count:32))
    check(t.valid&&t.bytes.count==289,"Exact transcript fixed encoding") // independently verified below
    // Independent Python cryptography X25519/HKDF/AES-GCM vector; exact binary encoding.
    func hex(_ d: Data) -> String { d.map { String(format:"%02x",$0) }.joined() }
    let vh=try Curve25519.KeyAgreement.PrivateKey(rawRepresentation:Data(0..<32))
    let vg=try Curve25519.KeyAgreement.PrivateKey(rawRepresentation:Data(32..<64))
    let vt=LiveInternetTranscript(reconnect:false,deployment:Data(repeating:1,count:32),room:room,
        hostID:Data(repeating:2,count:32),guestID:Data(repeating:3,count:32),
        hostExchange:vh.publicKey.rawRepresentation,guestExchange:vg.publicKey.rawRepresentation,
        hostNonce:Data(repeating:4,count:32),guestNonce:Data(repeating:5,count:32))
    check(hex(vt.digest)=="5921c0f23e3011ca5441b669e525e35c0bbcc2cf6ffe2465c2b4eaad21d8a44a","Independent transcript digest vector")
    let vk=try LiveInternetKeys.derive(exchange:vh,remote:vg.publicKey.rawRepresentation,secret:Data(repeating:6,count:32),transcript:vt)
    check(vk.hostToGuest.withUnsafeBytes {hex(Data($0))}=="b1221eb32ce5221a083f512dcd1db51e2d1f0f4e3c172ff3526d05dbdd0c3ae3","Independent HKDF vector")
    var vc=LiveInternetCipher(key:vk.hostToGuest,transcript:vt.digest,direction:0)
    check(hex(try vc.seal(.wire,data:Data([9,8,7])))=="0103000000000000000000f87eba957c7019ba82eca6a182fb3a771eb73079","Independent AES-GCM/AAD frame vector")
    let mac=LiveInternetFormat.mac(t.proof(.guest),secret:secret)
    check(LiveInternetFormat.verify(mac,data:t.proof(.guest),secret:secret),"Valid invite possession proof")
    check(!LiveInternetFormat.verify(mac,data:t.proof(.host),secret:secret),"Cross-role proof rejected")
    check(!LiveInternetFormat.verify(mac,data:t.proof(.guest),secret:Data(repeating:2,count:32)),"Wrong secret rejected")
    let sig=try guest.sign(t.proof(.guest))
    check(LiveInternetIdentity.verify(sig,t.proof(.guest),publicKey:guest.publicKey),"Valid Ed25519 proof")
    check(!LiveInternetIdentity.verify(sig,t.proof(.guest),publicKey:host.publicKey),"Wrong signing key rejected")
    let h=try LiveInternetKeys.derive(exchange:hx,remote:gx.publicKey.rawRepresentation,secret:secret,transcript:t)
    let g=try LiveInternetKeys.derive(exchange:gx,remote:hx.publicKey.rawRepresentation,secret:secret,transcript:t)
    check(h.reconnect==g.reconnect,"Independent peers derive shared reconnect secret")
    var send=LiveInternetCipher(key:h.hostToGuest,transcript:t.digest,direction:0)
    var receive=LiveInternetCipher(key:g.hostToGuest,transcript:t.digest,direction:0)
    let message=try send.seal(.wire,data:Data([9,8,7]))
    let data=try receive.open(message)
    check(data.0 == .wire && data.1 == Data([9,8,7]),"Actual AES-GCM frame decrypted")
    expectThrow("Replay frame refused"){_ = try receive.open(message)}
    let next=try send.seal(.heartbeat)
    var bad=next;bad[bad.count-1]^=1
    expectThrow("Altered GCM tag refused"){_ = try receive.open(bad)}
    check(try receive.open(next).0 == .heartbeat,"Rejected tamper does not consume counter")
    var wrong=LiveInternetCipher(key:g.guestToHost,transcript:t.digest,direction:1)
    expectThrow("Cross-direction frame refused"){_ = try wrong.open(message)}
    let tooLarge=Data(repeating:0,count:LiveLANRules.maxMessageBytes+1)
    expectThrow("Oversized plaintext refused"){_ = try send.seal(.wire,data:tooLarge)}
    check(LiveInternetTiming.lead(maxRTT:0.08,jitter:0.01)==0.75 && !LiveInternetTiming.acceptable(maxRTT:1.1,jitter:0.1),"WAN lead and degraded timing bounds")
    var clock = LiveLANClock()
    clock.observe(sent:0,hostReceived:0.04,hostSent:0.04,received:0.08)
    clock.observe(sent:1,hostReceived:2.1,hostSent:2.1,received:3.2)
    check(clock.offset != nil && !clock.internetQualityValid && clock.maxRTT>2,
          "Slow outlier cannot be masked by earlier healthy scheduling sample")
    try LiveInternetLink.runHandshakeChecks(check)
} catch { print("Unexpected crypto test error: "+String(describing:type(of:error))); failed+=1 }
print("LIVE Internet crypto/link: \(passed) passed, \(failed) failed")
if failed>0 { exit(1) }

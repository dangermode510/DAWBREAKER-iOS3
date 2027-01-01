import Foundation
runWorker { req in
    if req.name == "PRISM EQ" {
        guard req.settings.isEmpty else { try reject("PRISM uses its specified fixed patch") }
        var patch=PrismPatch()
        patch.bands[0].used=true;patch.bands[0].shape = .lowCut;patch.bands[0].frequency=80
        patch.bands[1].used=true;patch.bands[1].shape = .bell;patch.bands[1].frequency=350;patch.bands[1].gain = -3;patch.bands[1].q=1.1
        patch.bands[2].used=true;patch.bands[2].shape = .highShelf;patch.bands[2].frequency=8000;patch.bands[2].gain=3
        let p=PrismEQProcessor();p.prepare(sampleRate:req.rate,maximumFrames:req.block);p.publish(patch,solo:nil);return p
    }
    guard let entry=KitSelfTest.allEffects.first(where:{$0.0==req.name}) else {try reject("unknown stock effect "+req.name)}
    let (_,make,index)=entry
    for key in req.settings.keys {guard index.lookup(key) != nil else {try reject("unknown stock parameter "+key)}}
    let p=KitEffectProcessor(typeID:"vocalchains",index:index,dsp:make(),mailbox:KitMailbox(values:index.values(from:req.settings)))
    p.prepare(sampleRate:req.rate,maximumFrames:req.block);p.reset();return p
}

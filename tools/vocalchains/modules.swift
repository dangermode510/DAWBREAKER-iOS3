import Foundation
runWorker { req in
    guard let d=EffectCatalog.descriptor(for:req.name) else {try reject("unknown module "+req.name)}
    for key in req.settings.keys {guard d.parameters.contains(where:{$0.id.rawValue==key}) else {try reject("unknown module parameter "+key)}}
    let p=d.make()
    p.prepare(sampleRate:req.rate,maximumFrames:req.block)
    for spec in d.parameters {p.setParameter(spec.id,value:spec.clamped(req.settings[spec.id.rawValue] ?? spec.defaultValue))}
    p.reset();return p
}

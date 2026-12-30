import Foundation

var checks = 0
for verified in [false, true] {
    for correctID in [false, true] {
        for nonConsumable in [false, true] {
            for revoked in [false, true] {
                for upgraded in [false, true] {
                    let expected = verified && correctID && nonConsumable && !revoked && !upgraded
                    let got = CrayonAccessPolicy.accepts(verified: verified,
                        productID: correctID ? CrayonAccessPolicy.productID : "unrelated.product",
                        nonConsumable: nonConsumable, revoked: revoked, upgraded: upgraded)
                    precondition(got == expected)
                    checks += 1
                }
            }
        }
    }
}
for debug in [false, true] {
    for sandbox in [false, true] {
        for owned in [false, true] {
            let preview = CrayonAccessPolicy.preview(debugBuild: debug, verifiedSandbox: sandbox)
            precondition(preview == (debug || sandbox))
            precondition(CrayonAccessPolicy.canUse(owned: owned, preview: preview) == (debug || sandbox || owned))
            checks += 2
        }
    }
}
print("\(checks) crayon access policy checks passed")

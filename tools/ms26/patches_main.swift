import Foundation
var pass = 0, fail = 0
func check(_ c: Bool, _ m: String) { if c { pass += 1 } else { fail += 1; print("FAIL:", m) } }
let f = MS26PatchList.factory
let banks = MS26PatchList.banks(f)
print("factory presets:", f.count, "banks:", banks)
check(!f.isEmpty, "factory not empty")
check(banks == MS26Banks.factory, "every factory bank in MS26 order")
let grouped = MS26PatchList.byBank(f) { $0 }
check(grouped.map(\.name) == banks, "Plug-in Presets › MS26 has a folder per bank, in MS26 order")
check(grouped.reduce(0) { $0 + $1.items.count } == f.count, "the bank folders hold every preset once")
for g in grouped {
    check(!g.items.isEmpty && g.items.allSatisfy { $0.bankName == g.name }, "\(g.name) holds only its own presets")
    check(g.items.map(\.id) == f.filter { $0.bankName == g.name }.map(\.id), "\(g.name) keeps the bank's own order")
}
check(f.indices.allSatisfy { MS26PatchList.libraryID(f[$0]) == "ms26.f\($0)" }, "factory ids match Library ids")
check(Set(f.map(\.id)).count == f.count, "factory preset ids unique")
check(MS26PatchList.factory.map(\.id) == MS26FactoryBank.makeAll().map(\.id), "factory ids stable across builds (favorites survive)")
var user = f[0]; user.bank = "NIGHT DRIVE"; user.isFactory = false
var mine = f[0]; mine.bank = nil; mine.isFactory = false
check(MS26PatchList.libraryID(user) == "ms26.u." + user.name, "saved id")
check(MS26PatchList.banks(f + [user, mine]).suffix(2) == [MS26Banks.user, "NIGHT DRIVE"], "USER then imported banks")
print("ms26 patches: \(pass) passed, \(fail) failed"); exit(fail == 0 ? 0 : 1)

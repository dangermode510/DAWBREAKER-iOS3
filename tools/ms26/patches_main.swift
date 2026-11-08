import Foundation
var pass = 0, fail = 0
func check(_ c: Bool, _ m: String) { if c { pass += 1 } else { fail += 1; print("FAIL:", m) } }
let f = MS26PatchList.factory
let banks = MS26PatchList.banks(f)
print("factory presets:", f.count, "banks:", banks)
check(!f.isEmpty, "factory not empty")
check(banks == MS26Banks.factory, "every factory bank in MS26 order")
check(MS26PatchList.filtered(f, bank: nil, category: nil).count == f.count, "ALL lists every preset")
for b in banks {
    let cats = MS26PatchList.categories(f, bank: b)
    check(!cats.isEmpty, "\(b) has categories")
    var n = 0
    for c in cats { let l = MS26PatchList.filtered(f, bank: b, category: c); n += l.count
        check(l.allSatisfy { $0.bankName == b && $0.category.uppercased() == c }, "\(b)/\(c) only its own") }
    check(n == f.filter { $0.bankName == b }.count, "\(b) categories cover the bank")
}
check(f.indices.allSatisfy { MS26PatchList.libraryID(f[$0]) == "ms26.f\($0)" }, "factory ids match Library ids")
check(Set(f.map(\.id)).count == f.count, "factory preset ids unique")
check(MS26PatchList.factory.map(\.id) == MS26FactoryBank.makeAll().map(\.id), "factory ids stable across builds (favorites survive)")
var user = f[0]; user.bank = "NIGHT DRIVE"; user.isFactory = false
var mine = f[0]; mine.bank = nil; mine.isFactory = false
check(MS26PatchList.libraryID(user) == "ms26.u." + user.name, "saved id")
check(MS26PatchList.banks(f + [user, mine]).suffix(2) == [MS26Banks.user, "NIGHT DRIVE"], "USER then imported banks")
print("ms26 patches: \(pass) passed, \(fail) failed"); exit(fail == 0 ? 0 : 1)

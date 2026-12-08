// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Danger Audio app AUv3 state → built-in plug-in state (pure)
//
// The Danger Audio apps compiled into DAWBREAKER (Stock/BuiltInApps.swift) each saved their
// own AUv3 `fullState` in older songs. These read those property lists and write the state the
// built-in plug-in restores from, so a song keeps its sound when it stops using the app.
// Foundation + Catalog/ParameterMap.swift only: also compiled on Linux by tools/builtinapps/check.sh.

enum AppStateConvert {
    /// The `fullState` dictionary kept in a slot's `auState` (nil when it isn't one).
    static func fullState(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    // MARK: Red Clip (aufx/rclp/Tdgr)

    /// Red Clip app keys: "redclip.params" = [parameter case name: value], "redclip.power".
    /// Built-in Red Clip state: ["params": [Float] in parameter order, "power": Bool, "version": 1].
    /// `names` / `defaults` are the parameters in order (Param.allCases). Nil when there is no
    /// Red Clip state (the built-in then starts at its defaults).
    static func redClip(_ data: Data?, names: [String], defaults: [Float]) -> Data? {
        guard let state = fullState(data), let saved = state["redclip.params"] as? [String: Any] else { return nil }
        let values: [Float] = names.indices.map { i in
            guard let n = saved[names[i]] as? NSNumber, n.floatValue.isFinite else { return defaults[i] }
            return n.floatValue
        }
        let power = (state["redclip.power"] as? Bool) ?? true
        let out: [String: Any] = ["params": values, "power": power, "version": 1]
        return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
    }

    // MARK: BreaKing (aumu/brbs/Tdgr)

    /// The BreaKing app's AUv3 kept its whole state (JSON) under "breakboss.state"; the built-in
    /// BreaKing restores from that same JSON. Nil when absent.
    static func breaKing(_ data: Data?) -> Data? {
        fullState(data)?["breakboss.state"] as? Data
    }

    // MARK: 500 RACK (aufx/d5rk/Dngr)

    /// One module of a 500 RACK app rack, as its JSON (`RackSlotState`) saved it.
    struct RackModule: Decodable, Equatable {
        var typeID: String
        /// The rack app shares DAWBREAKER's parameter ids (Catalog/ParameterMap.swift).
        var parameters: ParameterValues
        var dryWet: Double
        var bypassed: Bool
        var muted: Bool
        var soloed: Bool
        var stockState: Data?

        enum CodingKeys: String, CodingKey { case typeID, parameters, dryWet, bypassed, muted, soloed, stockState }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            typeID = try c.decode(String.self, forKey: .typeID)
            parameters = Self.parameters(in: c)
            dryWet = try c.decodeIfPresent(Double.self, forKey: .dryWet) ?? 1
            bypassed = try c.decodeIfPresent(Bool.self, forKey: .bypassed) ?? false
            muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
            soloed = try c.decodeIfPresent(Bool.self, forKey: .soloed) ?? false
            stockState = try c.decodeIfPresent(Data.self, forKey: .stockState)
        }

        /// DAWBREAKER saves parameter values as a JSON object ("press.threshold": -12); the rack
        /// app writes the flat list ["press.threshold", -12, …]. Both read; anything else is empty.
        private static func parameters(in c: KeyedDecodingContainer<CodingKeys>) -> ParameterValues {
            if let keyed = try? c.decodeIfPresent(ParameterValues.self, forKey: .parameters) { return keyed }
            guard var list = try? c.nestedUnkeyedContainer(forKey: .parameters) else { return [:] }
            var out = ParameterValues()
            while !list.isAtEnd {
                guard let id = try? list.decode(String.self), let value = try? list.decode(Double.self) else { break }
                out[ParameterID(rawValue: id)] = value
            }
            return out
        }
    }

    private struct RackFile: Decodable {
        var slots: [RackModule?]?
        var bayDecibels: [Double]?
        var inputDecibels: Double?
        var outputDecibels: Double?
    }

    /// A rack the Efx Rack can play the same way: its modules in signal order, each with
    /// `bypassed` already meaning "out of circuit" (IN off, muted, or not soloed while another
    /// one is). Nil when the rack can't be played the same without the app: a bay fader or the
    /// input / output level not at 0 dB, more modules than `freeBays`, or a module DAWBREAKER
    /// doesn't have (`known`).
    static func rack500(_ data: Data?, freeBays: Int, known: (String) -> Bool) -> [RackModule]? {
        guard let state = fullState(data), let json = state["dawbreaker500.rack"] as? Data,
              let rack = try? JSONDecoder().decode(RackFile.self, from: json) else { return nil }
        let flat = { (v: Double?) in abs(v ?? 0) < 0.001 }
        guard flat(rack.inputDecibels), flat(rack.outputDecibels), (rack.bayDecibels ?? []).allSatisfy({ flat($0) }) else { return nil }
        let modules = (rack.slots ?? []).compactMap { $0 }
        guard modules.count <= freeBays, modules.allSatisfy({ known($0.typeID) }) else { return nil }
        let anySolo = modules.contains { $0.soloed }
        return modules.map { m in
            var out = m
            out.bypassed = m.bypassed || m.muted || (anySolo && !m.soloed)
            out.dryWet = m.dryWet.isFinite ? min(max(m.dryWet, 0), 1) : 1
            return out
        }
    }
}


// Test-only fixture appended to actual implementation. Fake route sends exactly the payloads
// production serializes, drives its real phase machine and does not use any external socket.
#if LIVE_INTERNET_TEST
extension LiveInternetLink {
    static func runHandshakeChecks(_ check: (Bool,String)->Void) throws {
        let endpoint = URL(string: "wss://example.test")!
        let hostRoom = UUID()
        let (host, invite) = makeHost(endpoint: endpoint, room: hostRoom, access: LiveInternetFormat.b64(Data(repeating: 7, count: 32)))!
        let guest = try makeGuest(endpoint: endpoint, invite: invite)
        var hostQueue: [URLSessionWebSocketTask.Message] = [], guestQueue: [URLSessionWebSocketTask.Message] = []
        host.testSend = { hostQueue.append($0); return true }
        guest.testSend = { guestQueue.append($0); return true }
        var approval: Data?, fingerprint: String?
        host.onApproval = { fingerprint = $0; approval = $1 }
        var hostConnected = 0, guestConnected = 0, received: [LiveLANWire] = []
        host.onConnection = { if $0 { hostConnected += 1 } }
        guest.onConnection = { if $0 { guestConnected += 1 } }
        guest.onMessage = { received.append($0) }
        func pump() throws {
            var rounds = 0
            while !hostQueue.isEmpty || !guestQueue.isEmpty {
                rounds += 1; guard rounds < 20 else { throw LiveInternetError.phase }
                while !hostQueue.isEmpty {
                    if case .data(let data) = hostQueue.removeFirst() { try guest.process(data) }
                }
                while !guestQueue.isEmpty {
                    if case .data(let data) = guestQueue.removeFirst() { try host.process(data) }
                }
            }
        }
        func begin() throws {
            let candidate = UUID().uuidString
            if !guest.routeAuthenticated {try guest.process(.init(type:"authenticated"))}
            if !host.routeAuthenticated {try host.process(.init(type:"authenticated"))}
            try guest.process(.init(type: "peer",candidate: candidate))
            try host.process(.init(type: "peer",candidate: candidate))
            try pump()
        }
        try begin()
        do {try host.process(.init(type:"authenticated"));check(false,"Repeated plaintext auth control rejected")}
        catch {check(true,"Repeated plaintext auth control rejected")}
        check(host.phase == .approval && approval != nil && fingerprint == guest.comparisonFingerprint, "Real handshake waits for host to compare fingerprint")
        check(!host.send(.ping(1)) && !guest.send(.ping(1)) && hostConnected == 0 && guestConnected == 0,
              "No application frame or connected signal before approval")
        host.approve(Data(repeating: 0,count:32))
        check(host.phase == .approval, "Stale approval digest rejected")
        host.approve(approval!)
        try pump()
        check(host.connected && guest.connected && hostConnected == 1 && guestConnected == 1, "Both actual phase machines require final encrypted confirmation")
        check(host.secret == nil && guest.secret == nil && host.pinned == guest.identity.publicKey && guest.pinned == host.identity.publicKey,
              "Invite secret erased; full signing keys pinned")
        check(host.reconnectSecret == guest.reconnectSecret, "Both staged identical reconnect secret")
        check(host.send(.ping(123)), "Authenticated real wire can send")
        let previous = hostQueue.compactMap { if case .data(let d)=$0 { return d };return nil }.first!
        try pump()
        check(received == [.ping(123)], "Actual protected messages decode to scoped wire")
        do {try guest.process(previous);check(false,"Replay rejected")}catch{check(true,"Replay rejected")}
        host.connected = false;guest.connected = false
        host.resetExchange();guest.resetExchange();host.routeAuthenticated=false;guest.routeAuthenticated=false
        try begin()
        check(host.connected && guest.connected && hostConnected==2 && guestConnected==2 && approval==nil,
              "Pinned reconnect completes fresh exchange without approving again")
        do {try guest.process(previous);check(false,"Old epoch ciphertext rejected")}catch{check(true,"Old epoch ciphertext rejected")}
        host.close();guest.close()
        check(hostQueue.contains { if case .string(let text) = $0 { return text.contains("revoke") }; return false },
            "Host close queues bounded relay revoke in fixture")
        check(host.secret==nil&&host.reconnectSecret==nil&&guest.reconnectSecret==nil,"Revoke destroys local session key material")
        let (h2, inv2)=makeHost(endpoint:endpoint,room:UUID(),access:LiveInternetFormat.b64(Data(repeating:8,count:32)))!
        let g2=try makeGuest(endpoint:endpoint,invite:inv2)
        h2.testSend={_ in true};g2.testSend={_ in true}
        let c=UUID().uuidString
        try h2.process(.init(type:"authenticated"));try g2.process(.init(type:"authenticated"))
        try h2.process(.init(type:"peer",candidate:c));try g2.process(.init(type:"peer",candidate:c))
        do {try g2.process(Data([1,3])+Data(repeating:0,count:32));check(false,"Pre-approval ciphertext rejected")}
        catch {check(true,"Pre-approval ciphertext rejected")}
        h2.close();g2.close()
        // Real state machine: interrupt an approved but not yet confirmed handshake.
        let (h3, inv3)=makeHost(endpoint:endpoint,room:UUID(),access:LiveInternetFormat.b64(Data(repeating:9,count:32)))!
        let g3=try makeGuest(endpoint:endpoint,invite:inv3)
        var h3Frames:[URLSessionWebSocketTask.Message]=[], g3Frames:[URLSessionWebSocketTask.Message]=[]
        h3.testSend={h3Frames.append($0);return true};g3.testSend={g3Frames.append($0);return true}
        let id=UUID().uuidString
        try h3.process(.init(type:"authenticated"));try g3.process(.init(type:"authenticated"))
        try h3.process(.init(type:"peer",candidate:id));try g3.process(.init(type:"peer",candidate:id))
        if case .data(let data)=h3Frames.removeFirst(){try g3.process(data)}
        if case .data(let data)=g3Frames.removeFirst(){try h3.process(data)}
        h3.approve(h3.transcript!.digest)
        check(h3.approved && !h3.everActive && h3.reconnectSecret != nil,"Host stages reconnect secret before confirmation")
        h3.interrupted("fixture interruption")
        check(h3.closed && h3.reconnectSecret==nil && h3Frames.contains { if case .string(let value)=$0 { return value.contains("revoke") };return false },
            "Interrupted initial approval retires invitation and attempts revoke")
        g3.close()
    }
}
#endif

// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
import FoundationNetworking
#endif
#if canImport(UIKit)
import UIKit
#endif

/// One outbound, system-TLS WebSocket. Crypto and application callbacks run on the session
/// queue, never on a render callback. No background service or persistent identity.
final class LiveInternetLink: NSObject, LiveLink, URLSessionTaskDelegate {
    private enum Phase { case waiting, hello, response, approval, confirmation, guestReady, hostReady, lastReady, active }
    private struct Control: Codable { var type: String; var token: String? = nil; var candidate: String? = nil }
    private let endpoint: URL
    private let deployment: Data
    private let identity: LiveInternetIdentity
    private let room: UUID
    private let role: LiveLANAuthor
    private let deadline: Double
    private let inviteDeadline: Double
    private var hostAccess: String?
    private var secret: Data?
    private var pinned: Data?
    private var reconnectSecret: Data?
    private let routeToken = LiveInternetFormat.b64(LiveInternetFormat.random())
    private var phase: Phase = .waiting
    private var routeAuthenticated = false
    private var closingRevoke = false
    private var peerGeneration: String?
    private var transcript: LiveInternetTranscript?
    private var ephemeral: Curve25519.KeyAgreement.PrivateKey?
    private var localNonce: Data?
    private var outgoing: LiveInternetCipher?
    private var incoming: LiveInternetCipher?
    private var approved = false
    private var everActive = false
    private var socket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var generation = UUID()
    private var heartbeat: DispatchWorkItem?
    private var routePulse: DispatchWorkItem?
    private var phaseDeadline: DispatchWorkItem?
    private var lastAuthenticated = 0.0
    private var queue: [URLSessionWebSocketTask.Message] = []
    private var queueBytes = 0
    private var sending = false
    private var closed = false
    private var suspensionObserver: NSObjectProtocol?
#if LIVE_INTERNET_TEST
    var testSend: ((URLSessionWebSocketTask.Message) -> Bool)?
#endif
    private(set) var connected = false
    var onConnection: (Bool) -> Void = { _ in }
    var onMessage: (LiveLANWire) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    var onApproval: (String?, Data?) -> Void = { _,_ in }
    var onStatus: (String) -> Void = { _ in }
    var onEnded: (String) -> Void = { _ in }

    static var configuredEndpoint: URL? {
        LiveInternetFormat.endpoint(Bundle.main.object(forInfoDictionaryKey: "LiveInternetRelayURL") as? String)
    }
    static func makeHost(endpoint: URL, room: UUID, access: String) -> (LiveInternetLink, String)? {
        guard LiveInternetFormat.unb64(access, count: 32) != nil else { return nil }
        let identity = LiveInternetIdentity(), secret = LiveInternetFormat.random()
        let deployment = LiveInternetFormat.deployment(endpoint)
        let invite = LiveInternetInvite(room: room, host: identity.publicKey, secret: secret,
                                        expiry: UInt64(Date().timeIntervalSince1970) + 600, deployment: deployment)
        return (LiveInternetLink(endpoint: endpoint, room: room, role: .host, identity: identity,
                                 secret: secret, pinned: nil, access: access), invite.encoded)
    }
    static func makeGuest(endpoint: URL, invite: String) throws -> LiveInternetLink {
        let decoded = try LiveInternetInvite.decode(invite, deployment: LiveInternetFormat.deployment(endpoint),
            now: UInt64(max(0, Date().timeIntervalSince1970)))
        return LiveInternetLink(endpoint: endpoint, room: decoded.room, role: .guest,
            identity: LiveInternetIdentity(), secret: decoded.secret, pinned: decoded.host, access: nil,
            inviteLifetime: Double(decoded.expiry) - Date().timeIntervalSince1970)
    }
    private init(endpoint: URL, room: UUID, role: LiveLANAuthor, identity: LiveInternetIdentity,
                 secret: Data, pinned: Data?, access: String?, inviteLifetime: Double = 600) {
        self.endpoint = endpoint; self.deployment = LiveInternetFormat.deployment(endpoint)
        self.room = room; self.role = role; self.identity = identity
        self.secret = secret; self.pinned = pinned; hostAccess = access
        let now = ProcessInfo.processInfo.systemUptime
        deadline = now + 4 * 3600; inviteDeadline = now + max(0, min(600, inviteLifetime))
        super.init()
#if canImport(UIKit)
        suspensionObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in self?.interrupted("LIVE paused in the background. Reconnect when ready.") }
#endif
    }
    var invitationRoom: UUID { room }
    var comparisonFingerprint: String { identity.fingerprint }
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func connect() {
        guard !closed, socket == nil, now < deadline, everActive || now < inviteDeadline else {
            onError("Internet session expired. Create a fresh invitation."); return
        }
        resetExchange()
        routeAuthenticated = false
        generation = UUID()
        let id = generation
        let url = endpoint.appendingPathComponent("v1").appendingPathComponent("room")
            .appendingPathComponent(room.uuidString).appendingPathComponent(role.rawValue)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let hostAccess { request.setValue("Bearer " + hostAccess, forHTTPHeaderField: "Authorization") }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        urlSession = session
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = LiveInternetFormat.maxWire
        socket = task; task.resume()
        onStatus(role == .host ? "Opening private Internet room…" : "Verifying invitation…")
        armPhase(15)
        guard control("auth", token: routeToken) else { interrupted("Could not open Internet session."); return }
        receiveNext(task, id)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    private func armPhase(_ seconds: Double) {
        phaseDeadline?.cancel()
        let id = generation, peer = peerGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id, self.peerGeneration == peer, !self.closed,
                  self.phase != .active else { return }
            self.interrupted("Internet verification timed out. Try a fresh invitation or reconnect.")
        }
        phaseDeadline = work; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func resetExchange() {
        phaseDeadline?.cancel(); phaseDeadline = nil
        heartbeat?.cancel(); heartbeat = nil
        phase = .waiting; transcript = nil; ephemeral = nil; localNonce = nil
        outgoing = nil; incoming = nil; peerGeneration = nil
        onApproval(nil,nil)
    }
    private func bytes(_ message: URLSessionWebSocketTask.Message) -> Int {
        switch message { case .data(let d): return d.count; case .string(let s): return s.utf8.count; @unknown default: return Int.max }
    }
    private func enqueue(_ message: URLSessionWebSocketTask.Message) -> Bool {
        let n = bytes(message)
#if LIVE_INTERNET_TEST
        if let testSend { return testSend(message) }
#endif
        guard socket != nil, !closed, n <= LiveInternetFormat.maxWire, queue.count < 128,
              queueBytes <= 2_097_152 - n else { return false }
        queue.append(message); queueBytes += n
        drain(); return true
    }
    private func drain() {
        guard !sending, let task = socket, let first = queue.first else { return }
        sending = true
        let id = generation
        Task { [weak self] in
            let didFail: Bool
            do { try await task.send(first); didFail = false } catch { didFail = true }
            DispatchQueue.main.async {
                guard let self, self.generation == id, self.socket === task else { return }
                if self.closingRevoke { self.sending = false; self.finishRevoke(task,id); return }
                guard !self.closed else { return }
                self.sending = false
                guard !didFail, !self.queue.isEmpty else { self.interrupted("Internet send failed. Local tape kept."); return }
                self.queueBytes -= self.bytes(self.queue.removeFirst())
                self.drain()
            }
        }
    }
    private func receiveNext(_ task: URLSessionWebSocketTask, _ id: UUID) {
        Task { [weak self] in
            let result: Result<URLSessionWebSocketTask.Message, Error>
            do { result = .success(try await task.receive()) } catch { result = .failure(error) }
            DispatchQueue.main.async {
                guard let self, !self.closed, self.generation == id, self.socket === task else { return }
                do {
                    let message = try result.get()
                    switch message {
                    case .string(let text):
                        guard text.utf8.count <= 2048, let c = try? JSONDecoder().decode(Control.self, from: Data(text.utf8)) else { throw LiveInternetError.invalid }
                        try self.process(c)
                    case .data(let data): try self.process(data)
                    @unknown default: throw LiveInternetError.invalid
                    }
                } catch { self.interrupted("Internet authentication or connection failed. No unverified edits accepted.") }
                if self.generation == id, self.socket === task, !self.closed { self.receiveNext(task, id) }
            }
        }
    }
    private func control(_ type: String, token: String? = nil, candidate: String? = nil) -> Bool {
        guard let data = try? JSONEncoder().encode(Control(type: type, token: token, candidate: candidate)),
              let string = String(data: data, encoding: .utf8) else { return false }
        return enqueue(.string(string))
    }
    private func process(_ c: Control) throws {
        switch c.type {
        case "authenticated":
            guard !routeAuthenticated, phase == .waiting, peerGeneration == nil else { throw LiveInternetError.phase }
            routeAuthenticated = true
            phaseDeadline?.cancel()
            scheduleRoutePulse()
            onStatus(role == .host ? "Share the private invitation. Waiting for guest…" : "Waiting for the host to verify…")
            if role == .guest { armPhase(60) }
        case "peer":
            guard routeAuthenticated, phase == .waiting, let candidate = c.candidate, UUID(uuidString: candidate) != nil else { throw LiveInternetError.phase }
            peerGeneration = candidate
            ephemeral = Curve25519.KeyAgreement.PrivateKey()
            localNonce = LiveInternetFormat.random()
            armPhase(60)
            if role == .host {
                guard now < deadline, everActive || (!approved && now < inviteDeadline) else { throw LiveInternetError.expired }
                phase = .response
                try sendHandshake(.hello, transcript: nil)
            } else { phase = .hello }
        case "left":
            guard c.candidate == peerGeneration else { return }
            // Tear down the entire route generation; queued old-epoch frames must never
            // cross a replacement socket. Both peers intentionally reconnect.
            interrupted("Internet peer disconnected. Reconnect the same verified session.")
        case "expired", "revoked": end("Internet session ended. Your local tape was kept.")
        case "rejected": end("The host declined this invitation. Local tape kept.")
        default: throw LiveInternetError.invalid
        }
    }
    private func authSecret() throws -> Data {
        guard let key = everActive ? reconnectSecret : secret, key.count == 32 else { throw LiveInternetError.authentication }
        return key
    }
    private func sendHandshake(_ kind: LiveInternetHandshake.Kind, transcript: LiveInternetTranscript?) throws {
        guard let ephemeral, let localNonce else { throw LiveInternetError.phase }
        let proof = transcript?.proof(role)
        let packet = LiveInternetHandshake(kind: kind, room: room, reconnect: everActive,
            identity: identity.publicKey, exchange: ephemeral.publicKey.rawRepresentation, nonce: localNonce,
            signature: try proof.map { try identity.sign($0) } ?? Data(),
            mac: try proof.map { LiveInternetFormat.mac($0, secret: try authSecret()) } ?? Data())
        guard enqueue(.data(try packet.encoded())) else { throw LiveInternetError.oversized }
    }
    private func makeTranscript(_ p: LiveInternetHandshake) throws -> LiveInternetTranscript {
        guard p.room == room, p.reconnect == everActive, let ephemeral, let localNonce,
              p.identity != identity.publicKey else { throw LiveInternetError.authentication }
        let local = ephemeral.publicKey.rawRepresentation
        return LiveInternetTranscript(reconnect: everActive, deployment: deployment, room: room,
            hostID: role == .host ? identity.publicKey : p.identity, guestID: role == .guest ? identity.publicKey : p.identity,
            hostExchange: role == .host ? local : p.exchange, guestExchange: role == .guest ? local : p.exchange,
            hostNonce: role == .host ? localNonce : p.nonce, guestNonce: role == .guest ? localNonce : p.nonce)
    }
    private func verify(_ p: LiveInternetHandshake, t: LiveInternetTranscript, remote: LiveLANAuthor) throws {
        let proof = t.proof(remote)
        guard LiveInternetIdentity.verify(p.signature, proof, publicKey: p.identity),
              try LiveInternetFormat.verify(p.mac, data: proof, secret: authSecret()) else { throw LiveInternetError.authentication }
    }
    private func key(_ t: LiveInternetTranscript) throws {
        guard let ephemeral else { throw LiveInternetError.phase }
        let remote = role == .host ? t.guestExchange : t.hostExchange
        let k = try LiveInternetKeys.derive(exchange: ephemeral, remote: remote, secret: authSecret(), transcript: t)
        outgoing = LiveInternetCipher(key: role == .host ? k.hostToGuest : k.guestToHost, transcript: t.digest, direction: role == .host ? 0 : 1)
        incoming = LiveInternetCipher(key: role == .host ? k.guestToHost : k.hostToGuest, transcript: t.digest, direction: role == .host ? 1 : 0)
        if !everActive { reconnectSecret = k.reconnect }
        self.ephemeral = nil
    }
    private func process(_ data: Data) throws {
        if data.prefix(2) == Data([1,0]) {
            let packet = try LiveInternetHandshake.decode(data)
            let t = try makeTranscript(packet)
            switch (role, phase, packet.kind) {
            case (.guest, .hello, .hello):
                guard packet.identity == pinned, everActive || now < inviteDeadline else { throw LiveInternetError.authentication }
                transcript = t
                phase = .response
                try sendHandshake(.response, transcript: t)
                onStatus("Compare your fingerprint with the host. Awaiting approval…")
            case (.host, .response, .response):
                try verify(packet, t: t, remote: .guest)
                transcript = t
                if everActive {
                    guard packet.identity == pinned else { throw LiveInternetError.authentication }
                    try accept(t)
                } else {
                    guard !approved, pinned == nil, now < inviteDeadline else { throw LiveInternetError.expired }
                    phase = .approval
                    onApproval(LiveInternetFormat.fingerprint(packet.identity), t.digest)
                    onStatus("Compare the guest fingerprint through your trusted channel, then approve.")
                }
            case (.guest, .response, .accept):
                guard let previous = transcript, previous.digest == t.digest, packet.identity == pinned else { throw LiveInternetError.authentication }
                try verify(packet, t: t, remote: .host)
                approved = true
                try key(t)
                phase = .guestReady
                armPhase(20)
                try sendSecure(.confirmation)
            default: throw LiveInternetError.phase
            }
            return
        }
        guard var reader = incoming else { throw LiveInternetError.phase }
        let (kind, payload) = try reader.open(data)
        incoming = reader; lastAuthenticated = now
        switch (role, phase, kind) {
        case (.host, .confirmation, .confirmation):
            phase = .hostReady; try sendSecure(.ready)
        case (.guest, .guestReady, .ready):
            phase = .lastReady; try sendSecure(.ready)
        case (.host, .hostReady, .ready):
            try sendSecure(.ready); activate()
        case (.guest, .lastReady, .ready): activate()
        case (_, .active, .wire):
            guard let wire = LiveLANCodec.decode(payload) else { throw LiveInternetError.invalid }
            onMessage(wire)
        case (_, .active, .heartbeat): break
        default: throw LiveInternetError.phase
        }
    }
    func approve(_ digest: Data) {
        guard role == .host, phase == .approval, let t = transcript, digest == t.digest,
              let candidate = peerGeneration, now < inviteDeadline, !approved else { return }
        approved = true; pinned = t.guestID
        onApproval(nil,nil)
        do {
            guard control("promote", candidate: candidate) else { throw LiveInternetError.phase }
            try accept(t)
        } catch { end("Approval could not complete. Start a fresh private invitation.") }
    }
    func reject(_ digest: Data) {
        guard phase == .approval, transcript?.digest == digest, let candidate = peerGeneration else { return }
        _ = control("reject", candidate: candidate)
        resetExchange()
        onStatus("Guest declined. Waiting for the intended person.")
    }
    private func accept(_ t: LiveInternetTranscript) throws {
        // Send the host's signed acceptance before consuming its ephemeral key.
        try sendHandshake(.accept, transcript: t)
        try key(t)
        phase = .confirmation; armPhase(20)
    }
    private func sendSecure(_ kind: LiveInternetPayload, _ payload: Data = Data()) throws {
        guard var writer = outgoing else { throw LiveInternetError.phase }
        let frame = try writer.seal(kind, data: payload)
        guard enqueue(.data(frame)) else { throw LiveInternetError.oversized }
        outgoing = writer
    }
    private func activate() {
        phaseDeadline?.cancel(); phaseDeadline = nil
        phase = .active; everActive = true; secret = nil; lastAuthenticated = now
        connected = true
        onApproval(nil,nil)
        scheduleHeartbeat()
        onConnection(true)
    }
    func send(_ message: LiveLANWire) -> Bool {
        guard !closed, connected, phase == .active, let bytes = LiveLANCodec.encode(message) else { return false }
        do { try sendSecure(.wire, bytes); return true }
        catch { interrupted("Internet send queue overloaded. Local tape kept."); return false }
    }
    private func scheduleRoutePulse() {
        routePulse?.cancel()
        let id = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id, !self.closed, self.socket != nil else { return }
            guard self.now < self.deadline, self.approved || self.everActive || self.now < self.inviteDeadline else {
                self.end("Private Internet invitation expired."); return
            }
            if !self.connected && !self.control("keepalive") { self.interrupted("Internet route unavailable."); return }
            self.scheduleRoutePulse()
        }
        routePulse = work; DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }
    private func scheduleHeartbeat() {
        heartbeat?.cancel()
        let id = generation, peer = peerGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id, self.peerGeneration == peer, self.connected, !self.closed else { return }
            guard self.now < self.deadline, self.now - self.lastAuthenticated <= 30 else {
                self.interrupted("Internet session heartbeat lost or expired."); return
            }
            do { try self.sendSecure(.heartbeat); self.scheduleHeartbeat() }
            catch { self.interrupted("Internet connection interrupted.") }
        }
        heartbeat = work; DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }
    private func closeSocket() {
        generation = UUID()
        closingRevoke = false; routeAuthenticated = false
        routePulse?.cancel(); routePulse = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        urlSession?.invalidateAndCancel(); urlSession = nil
        queue.removeAll(); queueBytes = 0; sending = false
        resetExchange()
    }
    private func interrupted(_ message: String) {
        guard !closed else { return }
        let was = connected
        connected = false
        if approved && !everActive || now >= deadline || !everActive && now >= inviteDeadline {
            // Retain the established route long enough to attempt ordered revoke, not clear
            // the socket before close(). Local keys/callbacks are invalidated immediately.
            end("Internet pairing expired or interrupted. Create a fresh invitation."); return
        }
        closeSocket()
        if was { onConnection(false) }
        onError(message)
    }
    private func end(_ message: String) {
        close()
        onEnded(message)
    }
    private func finishRevoke(_ task: URLSessionWebSocketTask, _ id: UUID) {
        guard closingRevoke, generation == id, socket === task else { return }
        // In-flight data send has completed; revoke is the only remaining frame.
        guard let data = try? JSONEncoder().encode(Control(type: "revoke")),
              let text = String(data: data, encoding: .utf8) else { closeSocket(); return }
        Task { [weak self] in
            try? await task.send(.string(text))
            DispatchQueue.main.async {
                guard let self, self.generation == id, self.socket === task else { return }
                self.closeSocket()
            }
        }
    }
    func close() {
        guard !closed else { return }
        closed = true; connected = false
        // Immediately clear secrets/state, all queued application frames, and deadlines.
        secret = nil; reconnectSecret = nil; pinned = nil; hostAccess = nil
        routePulse?.cancel(); routePulse = nil; resetExchange()
        queue.removeAll(); queueBytes = 0
        if let observer = suspensionObserver { NotificationCenter.default.removeObserver(observer); suspensionObserver = nil }
#if LIVE_INTERNET_TEST
        if role == .host, let testSend { _ = testSend(.string("{\"type\":\"revoke\"}")) }
#endif
        guard role == .host, let task = socket else { closeSocket(); return }
        closingRevoke = true
        let id = generation
        if !sending { finishRevoke(task,id) }
        // If an in-flight send or network stalls, fail closed after one second. The relay
        // must not be assumed reachable and the local session is already revoked.
        DispatchQueue.main.asyncAfter(deadline: .now()+1) { [weak self] in
            guard let self, self.generation == id, self.socket === task else { return }
            self.closeSocket()
        }
    }
    deinit { if let observer = suspensionObserver { NotificationCenter.default.removeObserver(observer) } }
}

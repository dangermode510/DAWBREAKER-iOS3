// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CryptoKit
import MultipeerConnectivity

/// Apple nearby discovery + encrypted reliable messages. Lifetime is one deliberate Host/Find
/// action. Main-queue callbacks are the only way this adapter touches the Session controller.
/// No socket, serialization, scheduling or delegate is reachable from an audio render callback.
final class LiveLANLink: NSObject, LiveLink {
    struct Room: Equatable, Identifiable {
        var id: UUID
        var label: String { "Room " + String(id.uuidString.prefix(8)) }
    }

    // The invitation carries only the public room UUID. The low-entropy proof code is used
    // for a mutual, domain-separated challenge after encrypted MCSession connectivity.
    // This is trusted-LAN proof-level consent, NOT an account identity or production PAKE.
    private enum Packet: Codable {
        case challenge(room: UUID, hostNonce: UUID)
        case response(guestNonce: UUID, proof: Data)
        case accepted(proof: Data)
        case message(LiveLANWire)
    }

    private static let service = "daw-live"
    private let peer = MCPeerID(displayName: "DAW-LIVE-" + String(UUID().uuidString.prefix(8)))
    private lazy var connection = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var advertisedRoom: UUID?
    private var pairingCode: String?
    private var discovered: [UUID: Set<MCPeerID>] = [:]
    private var expectedPeer: MCPeerID?
    private var linkedPeer: MCPeerID?
    private var pairedPeer: MCPeerID?
    private var invitedRoom: UUID?
    private var guestCode: String?
    private var hostNonce: UUID?
    private var guestNonce: UUID?
    private var isClosed = false
    private var inviteGeneration = UUID()
    private var invalidInvites = 0
    private(set) var connected = false

    var onRooms: ([Room]) -> Void = { _ in }
    var onConnection: (Bool) -> Void = { _ in }
    var onMessage: (LiveLANWire) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }

    func host(room: UUID, code: String) {
        guard !isClosed, advertiser == nil, browser == nil else { return }
        connection.delegate = self
        advertisedRoom = room
        pairingCode = code
        let advertiser = MCNearbyServiceAdvertiser(peer: peer,
            discoveryInfo: ["room": room.uuidString, "version": "2"], serviceType: Self.service)
        self.advertiser = advertiser
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
    }

    func browse() {
        guard !isClosed, browser == nil, advertiser == nil else { return }
        connection.delegate = self
        let browser = MCNearbyServiceBrowser(peer: peer, serviceType: Self.service)
        self.browser = browser
        browser.delegate = self
        browser.startBrowsingForPeers()
    }

    func invite(room: UUID, code: String) -> Bool {
        guard !isClosed, !connected, linkedPeer == nil, let browser, let peers = discovered[room],
              peers.count == 1, let target = peers.first,
              code.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else { return false }
        if let pairedPeer, pairedPeer != target { return false }
        expectedPeer = target
        invitedRoom = room
        guestCode = code
        let generation = UUID()
        inviteGeneration = generation
        // Code is never in nearby discovery or invitation context.
        browser.invitePeer(target, to: connection, withContext: Data(room.uuidString.utf8), timeout: 12)
        DispatchQueue.main.asyncAfter(deadline: .now() + 13) { [weak self] in
            guard let self, !self.isClosed, !self.connected, self.inviteGeneration == generation else { return }
            self.failHandshake("Could not join. Check the code and Local Network access, then retry.")
        }
        return true
    }

    @discardableResult
    func send(_ message: LiveLANWire) -> Bool {
        guard !isClosed, connected else { return false }
        return sendPacket(.message(message))
    }

    private func sendPacket(_ packet: Packet) -> Bool {
        guard let target = linkedPeer, connection.connectedPeers.contains(target),
              let data = try? JSONEncoder().encode(packet), data.count <= LiveLANRules.maxMessageBytes else { return false }
        do {
            try connection.send(data, toPeers: [target], with: .reliable)
            return true
        } catch {
            onError("Connection interrupted. Reconnect to receive the host's latest state.")
            return false
        }
    }

    private func proof(_ code: String, room: UUID, host: UUID, guest: UUID, author: LiveLANAuthor) -> Data {
        let data = LiveLANRules.pairingTranscript(room: room, hostNonce: host, guestNonce: guest, author: author)
        return Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: Data(code.utf8))))
    }

    private func verifies(_ mac: Data, code: String, room: UUID, host: UUID, guest: UUID, author: LiveLANAuthor) -> Bool {
        guard mac.count == 32 else { return false }
        let data = LiveLANRules.pairingTranscript(room: room, hostNonce: host, guestNonce: guest, author: author)
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: data, using: SymmetricKey(data: Data(code.utf8)))
    }

    private func authenticated() {
        guard let linkedPeer, !connected else { return }
        pairedPeer = linkedPeer
        connected = true
        inviteGeneration = UUID()
        hostNonce = nil; guestNonce = nil; guestCode = nil
        onConnection(true)
    }

    private func retireConnection() {
        // A new MCSession per attempt ensures queued state/data/certificate callbacks from a
        // previously paired session cannot satisfy the new attempt's peer-only checks.
        connection.delegate = nil
        connection.disconnect()
        connection = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        connection.delegate = self
    }

    private func failHandshake(_ reason: String) {
        if advertisedRoom != nil && !connected { invalidInvites += 1 }
        let was = connected
        connected = false
        linkedPeer = nil; expectedPeer = nil
        hostNonce = nil; guestNonce = nil; guestCode = nil
        inviteGeneration = UUID()
        retireConnection()
        if was { onConnection(false) }
        onError(advertisedRoom != nil && invalidInvites >= 20
            ? "Too many incorrect room proofs. Leave and start a fresh room." : reason)
    }

    private func process(_ packet: Packet) {
        guard !isClosed, linkedPeer != nil else { return }
        if connected {
            if case .message(let message) = packet { onMessage(message) }
            return
        }
        switch packet {
        case .challenge(let room, let host):
            guard advertisedRoom == nil, room == invitedRoom, let code = guestCode, guestNonce == nil else { return }
            hostNonce = host
            let guest = UUID()
            guestNonce = guest
            guard sendPacket(.response(guestNonce: guest, proof: proof(code, room: room, host: host, guest: guest, author: .guest))) else {
                failHandshake("Could not exchange LIVE room proof."); return
            }
        case .response(let guest, let mac):
            guard let room = advertisedRoom, let host = hostNonce, let code = pairingCode else { return }
            guard verifies(mac, code: code, room: room, host: host, guest: guest, author: .guest) else {
                failHandshake("Incorrect LIVE room code. Retry with the intended iPad."); return
            }
            guard sendPacket(.accepted(proof: proof(code, room: room, host: host, guest: guest, author: .host))) else {
                failHandshake("Could not complete LIVE room proof."); return
            }
            authenticated()
        case .accepted(let mac):
            guard let room = invitedRoom, let host = hostNonce, let guest = guestNonce, let code = guestCode,
                  advertisedRoom == nil else { return }
            guard verifies(mac, code: code, room: room, host: host, guest: guest, author: .host) else {
                failHandshake("Host room proof did not match. Start a fresh trusted room."); return
            }
            authenticated()
        case .message:
            // No edit, snapshot, clock, or transport message is accepted before mutual proof.
            failHandshake("Unverified LIVE peer refused.")
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        inviteGeneration = UUID()
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser?.delegate = nil
        browser?.delegate = nil
        connection.delegate = nil
        connection.disconnect()
        advertiser = nil
        browser = nil
        connected = false
        discovered.removeAll()
        expectedPeer = nil; linkedPeer = nil; pairedPeer = nil
        pairingCode = nil; guestCode = nil; hostNonce = nil; guestNonce = nil
        onRooms = { _ in }; onConnection = { _ in }; onMessage = { _ in }; onError = { _ in }
    }

    private func publishRooms() {
        // A colliding or spoofed room identifier is ambiguous, not a replacement for the
        // first observed peer. Never choose either automatically.
        onRooms(discovered.filter { $0.value.count == 1 }.keys.map { Room(id: $0) }.sorted { $0.label < $1.label })
    }
}

extension LiveLANLink: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.advertiser === advertiser, !self.connected, self.linkedPeer == nil,
                  let room = self.advertisedRoom, self.invalidInvites < 20,
                  self.expectedPeer == nil || self.expectedPeer == peerID,
                  self.pairedPeer == nil || self.pairedPeer == peerID else {
                invitationHandler(false, nil); return
            }
            guard let context, context.count == 36,
                  String(data: context, encoding: .utf8) == room.uuidString else {
                invitationHandler(false, nil); return
            }
            self.expectedPeer = peerID
            invitationHandler(true, self.connection)
        }
    }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.advertiser === advertiser else { return }
            self.onError("Room advertising unavailable. Enable Local Network access in Settings and try again.")
        }
    }
}

extension LiveLANLink: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard info?["version"] == "2", let text = info?["room"], let room = UUID(uuidString: text) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.browser === browser else { return }
            // A bounded list and at most a few colliding peer identities per room.
            guard self.discovered.count < 64 || self.discovered[room] != nil,
                  (self.discovered[room]?.count ?? 0) < 4 else { return }
            self.discovered[room, default: []].insert(peerID)
            self.publishRooms()
        }
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.browser === browser else { return }
            for room in Array(self.discovered.keys) {
                self.discovered[room]?.remove(peerID)
                if self.discovered[room]?.isEmpty == true { self.discovered[room] = nil }
            }
            self.publishRooms()
        }
    }
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.browser === browser else { return }
            self.onError("Nearby rooms unavailable. Enable Local Network access in Settings and try again.")
        }
    }
}

extension LiveLANLink: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.connection === session,
                  peerID == self.expectedPeer || peerID == self.linkedPeer || (self.connected && peerID == self.pairedPeer) else { return }
            switch state {
            case .connected:
                guard self.linkedPeer == nil else { return }
                self.linkedPeer = peerID
                if let room = self.advertisedRoom {
                    let nonce = UUID()
                    self.hostNonce = nonce
                    guard self.sendPacket(.challenge(room: room, hostNonce: nonce)) else {
                        self.failHandshake("Could not start room proof."); return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                        guard let self, !self.isClosed, !self.connected, self.hostNonce == nonce else { return }
                        self.failHandshake("Room proof expired. The host can wait for a new invitation.")
                    }
                }
            case .notConnected:
                let wasConnected = self.connected
                self.connected = false
                self.expectedPeer = nil; self.linkedPeer = nil
                self.hostNonce = nil; self.guestNonce = nil; self.guestCode = nil
                self.inviteGeneration = UUID()
                self.retireConnection()
                if wasConnected { self.onConnection(false) }
                else { self.onError("Could not connect. Check the room code and retry.") }
            case .connecting: break
            @unknown default: break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data.count <= LiveLANRules.maxMessageBytes,
              let packet = try? JSONDecoder().decode(Packet.self, from: data) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.connection === session, self.linkedPeer == peerID else { return }
            self.process(packet)
        }
    }

    // This proof is message-only. Streams and file resources are never handed to the DAW.
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {
        stream.close()
    }
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) { progress.cancel() }
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    // Ephemeral MCSession certificate identity is limited to the selected peer; the HMAC
    // challenge happens after the encrypted link. Production will need authenticated identity.
    func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?,
                 fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, self.connection === session else { certificateHandler(false); return }
            certificateHandler(peerID == self.expectedPeer || peerID == self.pairedPeer)
        }
    }
}

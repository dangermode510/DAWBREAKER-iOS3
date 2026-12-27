// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto // test-only Swift Crypto on Linux; iOS uses system CryptoKit.
#endif

enum LiveInternetError: Error { case invalid, expired, authentication, phase, counter, oversized }

enum LiveInternetFormat {
    static let maxWire = LiveLANRules.maxMessageBytes + 128
    static let maxHandshake = 4096
    static func random(_ n: Int = 32) -> Data {
        var rng = SystemRandomNumberGenerator()
        return Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &rng) })
    }
    static func hash(_ d: Data) -> Data { Data(SHA256.hash(data: d)) }
    static func b64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func unb64(_ s: String, count: Int) -> Data? {
        guard s.utf8.count <= 512, s.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        let raw = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padded = raw + String(repeating: "=", count: (4 - raw.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.count == count, b64(data) == s else { return nil }
        return data
    }
    static func be(_ n: UInt64) -> Data { Data((0..<8).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
    static func number(_ d: Data) -> UInt64 { d.reduce(0) { ($0 << 8) | UInt64($1) } }
    static func tag(_ s: String) -> Data { Data(s.utf8) + Data([0]) }
    static func uuid(_ raw: Data) -> UUID? {
        guard raw.count == 36, let text = String(data: raw, encoding: .ascii),
              let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }
    static func fingerprint(_ pub: Data) -> String { hash(pub).map { String(format: "%02X", $0) }.joined() }
    static func endpoint(_ value: String?) -> URL? {
        guard let value, let c = URLComponents(string: value), c.scheme == "wss",
              let host = c.host, !host.isEmpty, host == host.lowercased(), c.port == nil,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/", let url = URL(string: "wss://" + host) else { return nil }
        return url
    }
    static func deployment(_ endpoint: URL) -> Data { hash(Data((endpoint.absoluteString + "/v1").utf8)) }
    static func mac(_ data: Data, secret: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: secret)))
    }
    static func verify(_ mac: Data, data: Data, secret: Data) -> Bool {
        mac.count == 32 && HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: data, using: SymmetricKey(data: secret))
    }
}
struct LiveInternetInvite: Equatable {
    let room: UUID
    let host: Data
    let secret: Data
    let expiry: UInt64
    let deployment: Data
    static let size = 4 + 1 + 36 + 32 + 32 + 8 + 32
    var encoded: String {
        LiveInternetFormat.b64(Data("DBLI".utf8) + Data([1]) + Data(room.uuidString.utf8) + host + secret
                               + LiveInternetFormat.be(expiry) + deployment)
    }
    static func decode(_ value: String, deployment: Data, now: UInt64) throws -> Self {
        guard let data = LiveInternetFormat.unb64(value, count: size), data.prefix(5) == Data("DBLI".utf8) + Data([1]),
              let room = LiveInternetFormat.uuid(Data(data[5..<41])),
              Data(data[113..<145]) == deployment else { throw LiveInternetError.invalid }
        let expiry = LiveInternetFormat.number(Data(data[105..<113]))
        guard expiry > now, expiry - now <= 600 else { throw LiveInternetError.expired }
        let host = Data(data[41..<73])
        _ = try Curve25519.Signing.PublicKey(rawRepresentation: host)
        return Self(room: room, host: host, secret: Data(data[73..<105]), expiry: expiry, deployment: deployment)
    }
}

struct LiveInternetIdentity {
    private let signing = Curve25519.Signing.PrivateKey()
    var publicKey: Data { signing.publicKey.rawRepresentation }
    var fingerprint: String { LiveInternetFormat.fingerprint(publicKey) }
    func sign(_ data: Data) throws -> Data { try signing.signature(for: data) }
    static func verify(_ signature: Data, _ data: Data, publicKey: Data) -> Bool {
        guard signature.count == 64, publicKey.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: data)
    }
}

struct LiveInternetTranscript {
    let reconnect: Bool
    let deployment: Data
    let room: UUID
    let hostID: Data
    let guestID: Data
    let hostExchange: Data
    let guestExchange: Data
    let hostNonce: Data
    let guestNonce: Data
    var valid: Bool { [deployment, hostID, guestID, hostExchange, guestExchange, hostNonce, guestNonce].allSatisfy { $0.count == 32 } }
    var bytes: Data {
        var d = LiveInternetFormat.tag("DAWBREAKER-LIVE-INTERNET-v1")
        d.append(reconnect ? 1 : 0); d.append(deployment); d.append(Data(room.uuidString.utf8))
        for f in [hostID, guestID, hostExchange, guestExchange, hostNonce, guestNonce] { d.append(f) }
        return d
    }
    var digest: Data { LiveInternetFormat.hash(bytes) }
    func proof(_ role: LiveLANAuthor) -> Data {
        LiveInternetFormat.tag("DBLI-PROOF-v1") + Data([role == .host ? 0 : 1]) + bytes
    }
}

struct LiveInternetKeys {
    let hostToGuest: SymmetricKey
    let guestToHost: SymmetricKey
    let reconnect: Data
    static func derive(exchange: Curve25519.KeyAgreement.PrivateKey, remote: Data,
                       secret: Data, transcript: LiveInternetTranscript) throws -> Self {
        guard transcript.valid, secret.count == 32, remote.count == 32 else { throw LiveInternetError.invalid }
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
        let shared = try exchange.sharedSecretFromKeyAgreement(with: key)
        let salt = LiveInternetFormat.mac(LiveInternetFormat.tag("DBLI-SALT-v1") + transcript.digest, secret: secret)
        func derive(_ label: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                sharedInfo: Data(label.utf8) + transcript.digest, outputByteCount: 32)
        }
        let reconnect = derive("DBLI-RECONNECT-v1").withUnsafeBytes { Data($0) }
        return Self(hostToGuest: derive("DBLI-H2G-v1"), guestToHost: derive("DBLI-G2H-v1"), reconnect: reconnect)
    }
}

enum LiveInternetPayload: UInt8 { case confirmation = 0, ready = 1, wire = 2, heartbeat = 3 }
struct LiveInternetCipher {
    let key: SymmetricKey
    let transcript: Data
    let direction: UInt8
    private(set) var next: UInt64 = 0
    init(key: SymmetricKey, transcript: Data, direction: UInt8) {
        self.key = key; self.transcript = transcript; self.direction = direction
    }
    private func header() -> Data { Data([1, 3, direction]) + LiveInternetFormat.be(next) }
    private func nonce() throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data([0,0,0,direction]) + LiveInternetFormat.be(next))
    }
    private func aad() -> Data { LiveInternetFormat.tag("DBLI-AEAD-v1") + transcript + header() }
    mutating func seal(_ kind: LiveInternetPayload, data: Data = Data()) throws -> Data {
        guard next < UInt64.max, data.count <= LiveLANRules.maxMessageBytes,
              kind == .wire || data.isEmpty else { throw LiveInternetError.oversized }
        let boxed = try AES.GCM.seal(Data([kind.rawValue]) + data, using: key, nonce: nonce(), authenticating: aad())
        let frame = header() + boxed.ciphertext + boxed.tag
        next += 1
        return frame
    }
    mutating func open(_ frame: Data) throws -> (LiveInternetPayload, Data) {
        guard next < UInt64.max, frame.count >= 28, frame.count <= LiveInternetFormat.maxWire,
              frame.prefix(11) == header() else { throw LiveInternetError.counter }
        let box = try AES.GCM.SealedBox(nonce: nonce(), ciphertext: Data(frame.dropFirst(11).dropLast(16)), tag: Data(frame.suffix(16)))
        let clear = try AES.GCM.open(box, using: key, authenticating: aad())
        guard let byte = clear.first, let kind = LiveInternetPayload(rawValue: byte),
              clear.count <= LiveLANRules.maxMessageBytes + 1, kind == .wire || clear.count == 1 else { throw LiveInternetError.invalid }
        next += 1
        return (kind, Data(clear.dropFirst()))
    }
}

/// Clear-text handshake envelope contains only public keys, nonces and proofs; the exact signed
/// transcript is binary above, not JSON. No invitation or reconnect secret enters the envelope.
struct LiveInternetHandshake: Codable {
    enum Kind: String, Codable { case hello, response, accept }
    var kind: Kind
    var room: UUID
    var reconnect: Bool
    var identity: Data
    var exchange: Data
    var nonce: Data
    var signature: Data
    var mac: Data
    var valid: Bool {
        identity.count == 32 && exchange.count == 32 && nonce.count == 32 &&
        (kind == .hello ? signature.isEmpty && mac.isEmpty : signature.count == 64 && mac.count == 32)
    }
    func encoded() throws -> Data {
        let bytes = Data([1, 0]) + (try JSONEncoder().encode(self))
        guard bytes.count <= LiveInternetFormat.maxHandshake else { throw LiveInternetError.oversized }
        return bytes
    }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= LiveInternetFormat.maxHandshake, data.prefix(2) == Data([1,0]) else { throw LiveInternetError.invalid }
        let message = try JSONDecoder().decode(Self.self, from: Data(data.dropFirst(2)))
        guard message.valid else { throw LiveInternetError.invalid }
        return message
    }
}

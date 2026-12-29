// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// tools/mp3/check.sh: encodes a two-tone stereo test (1 kHz left, 440 Hz right, plus a decaying
// noise burst every half second) at each MPEG-1 rate and bit rate, then checks the stream.
let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp"
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }

let ffmpeg = ["/usr/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg"].first { FileManager.default.fileExists(atPath: $0) }

for rate in MP3Encoder.sampleRates {
    for kbps in MP3Encoder.bitrates {
        let n = rate * 3
        var l = [Float](repeating: 0, count: n), r = l
        var seed: UInt32 = 1
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (Double(seed >> 8) / Double(1 << 24) - 0.5) * 0.2 * exp(-t.truncatingRemainder(dividingBy: 0.5) * 10)
            l[i] = Float(0.4 * sin(2 * Double.pi * 1_000 * t) + noise)
            r[i] = Float(0.3 * sin(2 * Double.pi * 440 * t) - noise)
        }
        let start = Date()
        let encoder = try! MP3Encoder(sampleRate: rate, bitrate: kbps)
        var stream: [UInt8] = []
        l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
            var i = 0
            while i < n { let c = min(10_000, n - i); stream += encoder.encode(left: lp.baseAddress! + i, right: rp.baseAddress! + i, count: c); i += c }
        } }
        stream += encoder.finish()
        let seconds = Date().timeIntervalSince(start)
        let name = "\(rate / 1000).\(rate % 1000 / 100) kHz \(kbps) kbps"
        check(MP3SelfTest.frameCount(stream, sampleRate: rate) == encoder.framesWritten, "\(name): frames chain (\(encoder.framesWritten) frames, \(String(format: "%.2f", seconds)) s to encode 3 s)")
        let expectedBytes = Double(kbps) * 1000 / 8 * Double(encoder.framesWritten * 1152) / Double(rate)
        check(abs(Double(stream.count) - expectedBytes) <= 1, "\(name): constant bit rate (\(stream.count) bytes)")

        guard let ffmpeg else { continue }
        var file = MP3Encoder.id3Tag(title: "check")
        let infoAt = file.count
        file += [UInt8](repeating: 0, count: encoder.infoFrameSize)
        file += stream
        file.replaceSubrange(infoAt..<infoAt + encoder.infoFrameSize, with: encoder.infoFrame())
        let mp3 = "\(folder)/check-\(rate)-\(kbps).mp3", pcm = mp3 + ".f32"
        try! Data(file).write(to: URL(fileURLWithPath: mp3))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-nostdin", "-y", "-v", "error", "-err_detect", "explode", "-i", mp3, "-f", "f32le", "-ac", "2", pcm]
        let errPipe = Pipe(); p.standardError = errPipe
        try! p.run(); p.waitUntilExit()
        let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        check(p.terminationStatus == 0 && errText.isEmpty, "\(name): ffmpeg decodes it strictly \(errText)")
        guard let data = FileManager.default.contents(atPath: pcm) else { continue }
        let decoded: [Float] = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        // Find the decoder delay on the left channel, then measure both channels after it.
        var bestDelay = 0, best = -Double.infinity
        for delay in 0..<2_400 where (delay + n) * 2 <= decoded.count {
            var c = 0.0
            for i in stride(from: 4_000, to: 4_000 + 4_096, by: 1) { c += Double(l[i]) * Double(decoded[(i + delay) * 2]) * (Double(r[i]) * Double(decoded[(i + delay) * 2 + 1]) >= 0 ? 1 : 0.5) }
            if c > best { best = c; bestDelay = delay }
        }
        for (ch, src) in [l, r].enumerated() {
            var sig = 0.0, err = 0.0, out = 0.0
            for i in 4_000..<(n - 4_000) {
                let x = Double(src[i]), y = Double(decoded[(i + bestDelay) * 2 + ch])
                sig += x * x; out += y * y; err += (x - y) * (x - y)
            }
            let snr = 10 * log10(sig / err), level = 10 * log10(out / sig)
            check(abs(level) < 0.5 && snr > (kbps >= 256 ? 20 : 14),
                  "\(name) ch \(ch): level \(String(format: "%+.2f", level)) dB, SNR \(String(format: "%.1f", snr)) dB (delay \(bestDelay))")
        }
    }
}
if ffmpeg == nil { print("(ffmpeg not found: decode checks skipped)") }
print(failures == 0 ? "MP3 CHECK PASSED" : "MP3 CHECK: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)

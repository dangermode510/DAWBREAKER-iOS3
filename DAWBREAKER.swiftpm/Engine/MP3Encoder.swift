// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MP3 encoder (DAWBREAKER's own; MPEG-1 Audio Layer III, written from ISO/IEC 11172-3)
//
// iPadOS has no MP3 encoder and the usual library (LAME) is LGPL C code: Swift Playgrounds can't
// build C, and the LGPL's "no further restrictions" clause clashes with the App Store's terms. So
// DAWBREAKER encodes MP3 itself. The MP3 patents ran out in 2017; the tables are the standard's
// (Engine/MP3Tables.swift). Pure Swift, no Apple frameworks, so it is also tested on Linux.
//
// What it makes: constant bit rate MPEG-1 Layer III, stereo, 32 / 44.1 / 48 kHz, 128-320 kbps.
//   1. Polyphase filterbank: 32 subbands, the standard's 512-tap analysis window.
//   2. 36-point MDCT per subband (long blocks, sine window) and the alias-reduction butterflies:
//      576 spectral lines per granule (two granules per 1152-sample frame).
//   3. Mid / side stereo when the two channels are alike (frame by frame).
//   4. A low-pass that fits the bit rate (no bits spent on what the rate can't carry cleanly).
//   5. Quantise with one step size per granule, found by a binary search for the finest step
//      whose Huffman-coded size fits the granule's share of the bit budget.
//   6. Huffman: big-values in three regions, each region's table and the region split chosen
//      for the fewest bits; quadruples of 0 / ±1 with count1 table A or B, whichever is smaller.
//   7. Bit reservoir: quiet granules leave bits behind (main_data_begin) for loud ones.
// The file starts with an ID3v2.4 tag (title, encoder) and an "Info" frame (frame and byte
// counts, so players show the right length), which `infoFrame()` fills in after the last frame.

final class MP3Encoder {
    struct EncoderError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The constant bit rates the export offers (kbps).
    static let bitrates = [128, 192, 256, 320]
    /// MPEG-1 sample rates. Anything else is converted before it gets here.
    static let sampleRates = [44100, 48000, 32000]
    /// Samples per channel in one frame.
    static let frameSamples = 1152

    let sampleRate: Int
    let bitrate: Int
    private let rateIndex: Int
    private let bitrateIndex: Int
    private let sfb: [Int]                  // long-block scale factor band edges (23 values)
    private let cutoffLine: Int             // spectral lines at or above this are dropped

    // Frame sizes (padding spreads 144 * bitrate / rate bytes evenly).
    private var slotRemainder = 0
    private(set) var framesWritten = 0
    private(set) var bytesWritten = 0

    // Analysis state, per channel.
    private var fifo = [[Double]](repeating: [Double](repeating: 0, count: 512), count: 2)
    private var fifoOffset = [0, 0]
    private var previousSubbands = [[Double]](repeating: [Double](repeating: 0, count: 18 * 32), count: 2)
    private var pending = [[Float]](repeating: [], count: 2)
    private var filterOut = [Double](repeating: 0, count: 64)
    private var mdctIn = [Double](repeating: 0, count: 36)

    // Quantiser scratch (one encoder runs on one thread at a time), made once: |line|^(3/4) and
    // sign of both channels, the lines of the gain being tried, and the Huffman cost sums.
    private var xr34 = [Double](repeating: 0, count: 2 * 576)
    private var negative = [Bool](repeating: false, count: 2 * 576)
    private var trial = [Int32](repeating: 0, count: 2 * 576)
    private var prefix = [Int](repeating: 0, count: MP3Encoder.candidateTable.count * MP3Encoder.prefixStride)
    private var unitSmall = [Int](repeating: 0, count: MP3Encoder.smallTableCount)
    private var span = [Int](repeating: -1, count: MP3Encoder.prefixStride * MP3Encoder.prefixStride)
    private var spanTable = [Int](repeating: 0, count: MP3Encoder.prefixStride * MP3Encoder.prefixStride)

    // Output: whole frames are kept until no later frame's main data can still land in them.
    private var output: [UInt8] = []
    private var outputBase = 0              // file offset of output[0]
    private var slots: [(start: Int, length: Int)] = []   // payload areas (file offsets) still writable
    private var fillSlot = 0
    private var fillOffset = 0
    private var reservoirBytes = 0          // bytes of main data that may start before this frame
    private let maxReservoirBytes = 511

    /// - Parameters: sampleRate 32000 / 44100 / 48000; bitrate one of `bitrates`.
    init(sampleRate: Int, bitrate: Int) throws {
        guard let r = MP3Encoder.sampleRates.firstIndex(of: sampleRate) else {
            throw EncoderError(message: "MP3 needs 32, 44.1 or 48 kHz (got \(sampleRate) Hz)")
        }
        let table = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        guard let b = table.firstIndex(of: bitrate), b > 0 else {
            throw EncoderError(message: "MP3 can't use \(bitrate) kbps")
        }
        self.sampleRate = sampleRate
        self.bitrate = bitrate
        rateIndex = r
        bitrateIndex = b
        sfb = MP3Encoder.bandEdges[r]
        let cutoffHz = MP3Encoder.lowpassHz(bitrate: bitrate, sampleRate: sampleRate)
        cutoffLine = min(576, Int((cutoffHz / (Double(sampleRate) / 2) * 576).rounded()))
    }

    /// The low-pass for a bit rate (what LAME-class encoders use at these rates).
    static func lowpassHz(bitrate: Int, sampleRate: Int) -> Double {
        let hz: Double
        switch bitrate {
        case ..<160: hz = 17_000
        case ..<224: hz = 19_000
        case ..<288: hz = 19_700
        default: hz = 20_500
        }
        return min(hz, Double(sampleRate) / 2)
    }

    // MARK: The file's start and end

    /// An ID3v2.4 tag with the title and the encoder's name.
    static func id3Tag(title: String) -> [UInt8] {
        func frame(_ id: String, _ text: String) -> [UInt8] {
            let body: [UInt8] = [3] + Array(text.utf8)          // 3 = UTF-8
            return Array(id.utf8) + syncsafe(body.count) + [0, 0] + body
        }
        let frames = frame("TIT2", title) + frame("TSSE", "DAWBREAKER")
        return Array("ID3".utf8) + [4, 0, 0] + syncsafe(frames.count) + frames
    }

    private static func syncsafe(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    /// The size of the "Info" frame that leads the audio.
    var infoFrameSize: Int { 144 * bitrate * 1000 / sampleRate }

    /// The "Info" frame (a silent frame carrying the stream's frame and byte counts). Write a
    /// placeholder of `infoFrameSize` bytes first; after `finish()` write this over it.
    func infoFrame() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: infoFrameSize)
        let header = frameHeader(padding: false, midSide: false)
        bytes.replaceSubrange(0..<4, with: header)
        var p = 4 + 32                      // after the (all-zero) side information
        func put32(_ v: Int) {
            bytes[p] = UInt8((v >> 24) & 0xFF); bytes[p + 1] = UInt8((v >> 16) & 0xFF)
            bytes[p + 2] = UInt8((v >> 8) & 0xFF); bytes[p + 3] = UInt8(v & 0xFF); p += 4
        }
        for c in "Info".utf8 { bytes[p] = c; p += 1 }
        put32(0x3)                          // frames and bytes fields present
        put32(framesWritten)
        put32(bytesWritten + infoFrameSize)
        return bytes
    }

    // MARK: Encoding

    /// Takes any number of samples (−1…1); returns the bytes that are final.
    func encode(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) -> [UInt8] {
        pending[0].append(contentsOf: UnsafeBufferPointer(start: left, count: count))
        pending[1].append(contentsOf: UnsafeBufferPointer(start: right, count: count))
        var consumed = 0
        while pending[0].count - consumed >= MP3Encoder.frameSamples {
            encodeFrame(from: consumed)
            consumed += MP3Encoder.frameSamples
        }
        if consumed > 0 {
            pending[0].removeFirst(consumed)
            pending[1].removeFirst(consumed)
        }
        return takeFinishedBytes(all: false)
    }

    /// Pads the last frame with silence, plus one more frame so the filterbank's delay plays
    /// out, and returns every byte still held.
    func finish() -> [UInt8] {
        let n = MP3Encoder.frameSamples
        let padded = (pending[0].count + n - 1) / n * n + n
        for c in 0..<2 { pending[c].append(contentsOf: [Float](repeating: 0, count: padded - pending[c].count)) }
        var start = 0
        while start + n <= pending[0].count { encodeFrame(from: start); start += n }
        pending = [[], []]
        return takeFinishedBytes(all: true)
    }

    private func takeFinishedBytes(all: Bool) -> [UInt8] {
        let keepFrom: Int
        if all || fillSlot >= slots.count {
            keepFrom = outputBase + output.count
            slots.removeAll(); fillSlot = 0; fillOffset = 0
        } else {
            keepFrom = slots[fillSlot].start - 36            // that frame's header
            slots.removeFirst(fillSlot); fillSlot = 0
        }
        let n = keepFrom - outputBase
        guard n > 0 else { return [] }
        let done = Array(output[0..<n])
        output.removeFirst(n)
        outputBase = keepFrom
        return done
    }

    // MARK: One frame

    private struct GranuleCode {
        var bigValues = 0
        var tables = (0, 0, 0)
        var region0 = 0
        var region1 = 0
        var count1B = false
        var bits = 0
    }

    private func encodeFrame(from start: Int) {
        // 1-2. Filterbank and MDCT: xr[granule][channel][576].
        var xr = [[[Double]]](repeating: [[Double]](repeating: [Double](repeating: 0, count: 576), count: 2), count: 2)
        for ch in 0..<2 {
            pending[ch].withUnsafeBufferPointer { samples in
                for gr in 0..<2 {
                    var current = [Double](repeating: 0, count: 18 * 32)
                    for t in 0..<18 {
                        analyse(samples, at: start + gr * 576 + t * 32, channel: ch, into: &current, row: t)
                        if t & 1 == 1 { for band in stride(from: 1, to: 32, by: 2) { current[t * 32 + band] = -current[t * 32 + band] } }
                    }
                    mdct(previous: previousSubbands[ch], current: current, into: &xr[gr][ch])
                    previousSubbands[ch] = current
                }
            }
        }

        // 3. Mid / side when the channels are alike.
        var midE = 0.0, sideE = 0.0
        for gr in 0..<2 {
            for k in 0..<cutoffLine {
                let m = xr[gr][0][k] + xr[gr][1][k], s = xr[gr][0][k] - xr[gr][1][k]
                midE += m * m; sideE += s * s
            }
        }
        let midSide = sideE < 0.35 * midE
        if midSide {
            let h = 1.0 / 2.0.squareRoot()
            for gr in 0..<2 {
                for k in 0..<576 {
                    let l = xr[gr][0][k], r = xr[gr][1][k]
                    xr[gr][0][k] = (l + r) * h; xr[gr][1][k] = (l - r) * h
                }
            }
        }

        // Frame size and the bit budget.
        let numerator = 144 * bitrate * 1000
        slotRemainder += numerator % sampleRate
        var padding = false
        if slotRemainder >= sampleRate { slotRemainder -= sampleRate; padding = true }
        let frameBytes = numerator / sampleRate + (padding ? 1 : 0)
        let payload = frameBytes - 4 - 32
        let meanGranule = payload * 8 / 2
        var reserve = reservoirBytes * 8

        // 4-6. Quantise and code each granule.
        var codes = [[GranuleCode]](repeating: [GranuleCode(), GranuleCode()], count: 2)
        var gains = [[0, 0], [0, 0]]
        var quantised = [[[Int32]]](repeating: [[Int32]](repeating: [], count: 2), count: 2)
        for gr in 0..<2 {
            let target = meanGranule + reserve / 2
            let result = quantiseGranule(xr[gr], budget: target)
            codes[gr] = result.codes
            gains[gr] = [result.gain, result.gain]
            quantised[gr] = result.ix
            reserve += meanGranule - (result.codes[0].bits + result.codes[1].bits)
        }

        // Main data bits.
        var main = BitWriter()
        for gr in 0..<2 {
            for ch in 0..<2 { writeHuffman(quantised[gr][ch], codes[gr][ch], to: &main) }
        }
        let mainBytes = main.bytes

        // Header and side information.
        var side = BitWriter()
        side.put(reservoirBytes, 9)
        side.put(0, 3)                        // private bits
        side.put(0, 8)                        // scfsi: no shared scale factors
        for gr in 0..<2 {
            for ch in 0..<2 {
                let c = codes[gr][ch]
                side.put(c.bits, 12)          // part2_3_length (no scale factor bits)
                side.put(c.bigValues, 9)
                side.put(gains[gr][ch], 8)
                side.put(0, 4)                // scalefac_compress
                side.put(0, 1)                // window_switching_flag: long blocks
                side.put(c.tables.0, 5); side.put(c.tables.1, 5); side.put(c.tables.2, 5)
                side.put(c.region0, 4)
                side.put(c.region1, 3)
                side.put(0, 1)                // preflag
                side.put(0, 1)                // scalefac_scale
                side.put(c.count1B ? 1 : 0, 1)
            }
        }
        let frameStart = outputBase + output.count
        output += frameHeader(padding: padding, midSide: midSide)
        output += side.bytes
        output += [UInt8](repeating: 0, count: payload)
        slots.append((start: frameStart + 36, length: payload))

        // Main data begins `reservoirBytes` before this frame's payload (where the fill is).
        place(mainBytes)
        var left = reservoirBytes + payload - mainBytes.count
        if left > maxReservoirBytes {           // stuffing: the reservoir can't point further back
            skip(left - maxReservoirBytes)
            left = maxReservoirBytes
        }
        reservoirBytes = left
        framesWritten += 1
        bytesWritten += frameBytes
    }

    private func frameHeader(padding: Bool, midSide: Bool) -> [UInt8] {
        var h = BitWriter()
        h.put(0x7FF, 11)
        h.put(3, 2)                           // MPEG-1
        h.put(1, 2)                           // Layer III
        h.put(1, 1)                           // no CRC
        h.put(bitrateIndex, 4)
        h.put(rateIndex, 2)
        h.put(padding ? 1 : 0, 1)
        h.put(0, 1)                           // private
        h.put(midSide ? 1 : 0, 2)             // 00 stereo, 01 joint stereo
        h.put(midSide ? 2 : 0, 2)             // mode extension: M/S on, intensity off
        h.put(0, 1)                           // copyright
        h.put(1, 1)                           // original
        h.put(0, 2)                           // no emphasis
        return h.bytes
    }

    private func place(_ bytes: [UInt8]) {
        var i = 0
        while i < bytes.count {
            let slot = slots[fillSlot]
            let n = min(slot.length - fillOffset, bytes.count - i)
            let at = slot.start + fillOffset - outputBase
            for j in 0..<n { output[at + j] = bytes[i + j] }
            i += n
            advance(n)
        }
    }

    private func skip(_ count: Int) {
        var left = count
        while left > 0 {
            let n = min(slots[fillSlot].length - fillOffset, left)
            left -= n
            advance(n)
        }
    }

    private func advance(_ n: Int) {
        fillOffset += n
        if fillOffset == slots[fillSlot].length && fillSlot < slots.count { fillSlot += 1; fillOffset = 0 }
    }

    // MARK: Filterbank and MDCT

    /// 32 new samples into the channel's window; 32 subband samples out (ISO 11172-3 C.1.3).
    private func analyse(_ samples: UnsafeBufferPointer<Float>, at start: Int, channel ch: Int, into out: inout [Double], row: Int) {
        var off = fifoOffset[ch]
        fifo[ch].withUnsafeMutableBufferPointer { x in
            filterOut.withUnsafeMutableBufferPointer { y in
                for i in 0..<32 { x[(off + 31 - i) & 511] = Double(samples[start + i]) }
                MP3Encoder.window.withUnsafeBufferPointer { c in
                    for i in 0..<64 {
                        var s = 0.0
                        for j in 0..<8 { s += x[(off + i + 64 * j) & 511] * c[i + 64 * j] }
                        y[i] = s
                    }
                }
                MP3Encoder.matrix.withUnsafeBufferPointer { m in
                    out.withUnsafeMutableBufferPointer { o in
                        for band in 0..<32 {
                            var s = 0.0
                            let base = band * 64
                            for k in 0..<64 { s += m[base + k] * y[k] }
                            o[row * 32 + band] = s
                        }
                    }
                }
            }
        }
        off = (off + 480) & 511
        fifoOffset[ch] = off
    }

    /// 18 previous + 18 current subband samples of each band → 18 lines, then the butterflies.
    private func mdct(previous: [Double], current: [Double], into xr: inout [Double]) {
        mdctIn.withUnsafeMutableBufferPointer { input in
            MP3Encoder.mdctTable.withUnsafeBufferPointer { cosTable in
                xr.withUnsafeMutableBufferPointer { xr in
                    for band in 0..<32 {
                        for k in 0..<18 {
                            input[k] = previous[k * 32 + band]
                            input[k + 18] = current[k * 32 + band]
                        }
                        for m in 0..<18 {
                            var s = 0.0
                            for k in 0..<36 { s += input[k] * cosTable[m * 36 + k] }
                            xr[band * 18 + m] = s
                        }
                        if band > 0 {
                            for i in 0..<8 {
                                let below = xr[(band - 1) * 18 + 17 - i], here = xr[band * 18 + i]
                                xr[(band - 1) * 18 + 17 - i] = below * MP3Encoder.aliasCS[i] + here * MP3Encoder.aliasCA[i]
                                xr[band * 18 + i] = here * MP3Encoder.aliasCS[i] - below * MP3Encoder.aliasCA[i]
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Quantising

    /// The finest global gain at which both channels fit `budget` bits (each at most 4095).
    /// Each gain is tried at most once (`tried`), and a channel that alone overruns the budget
    /// ends its try: the same gain as trying every channel of every step in full, far sooner.
    private func quantiseGranule(_ xr: [[Double]], budget: Int) -> (gain: Int, ix: [[Int32]], codes: [GranuleCode]) {
        let cut = cutoffLine
        var peak = 0.0
        xr34.withUnsafeMutableBufferPointer { x34 in
            negative.withUnsafeMutableBufferPointer { neg in
                for ch in 0..<2 {
                    xr[ch].withUnsafeBufferPointer { v in
                        for k in 0..<cut {
                            neg[ch * 576 + k] = v[k] < 0
                            let a = abs(v[k])
                            let q = (a * a.squareRoot()).squareRoot()    // |v|^(3/4)
                            x34[ch * 576 + k] = q
                            peak = max(peak, q)
                        }
                    }
                }
            }
        }
        let silent = [[Int32]](repeating: [Int32](repeating: 0, count: 576), count: 2)
        if peak == 0 { return (210, silent, [GranuleCode(), GranuleCode()]) }
        var tried = [Int8](repeating: 0, count: 256)          // 0 not yet, 1 fits, −1 doesn't
        func fits(_ gain: Int) -> Bool {
            if tried[gain] == 0 { tried[gain] = quantise(gain, peak: peak, budget: budget) != nil ? 1 : -1 }
            return tried[gain] == 1
        }
        // Binary search for the smallest gain that fits, then step up if size isn't monotonic.
        var lo = 0, hi = 255
        while lo < hi {
            let mid = (lo + hi) / 2
            if fits(mid) { hi = mid } else { lo = mid + 1 }
        }
        var gain = lo
        while gain < 255, !fits(gain) { gain += 1 }
        guard let codes = quantise(gain, peak: peak, budget: budget) else { return (gain, silent, [GranuleCode(), GranuleCode()]) }
        return (gain, [Array(trial[0..<576]), Array(trial[576..<1152])], [codes.0, codes.1])
    }

    /// Both channels' lines at `gain` into `trial`, and their coding; nil when they don't fit.
    private func quantise(_ gain: Int, peak: Double, budget: Int) -> (GranuleCode, GranuleCode)? {
        let step = pow(2.0, -0.1875 * Double(gain - 210))
        guard peak * step + 0.4054 < 8207 else { return nil }
        let cut = cutoffLine
        var codes = (GranuleCode(), GranuleCode())
        for ch in 0..<2 {
            let o = ch * 576
            xr34.withUnsafeBufferPointer { x34 in
                negative.withUnsafeBufferPointer { neg in
                    trial.withUnsafeMutableBufferPointer { ix in
                        for k in 0..<cut {
                            let q = Int32(x34[o + k] * step + 0.4054)
                            ix[o + k] = neg[o + k] ? -q : q
                        }
                    }
                }
            }
            let code = trial.withUnsafeBufferPointer { countBits(UnsafeBufferPointer(rebasing: $0[o..<(o + 576)])) }
            if code.bits > 4095 || code.bits > budget { return nil }
            if ch == 0 { codes.0 = code } else { codes.1 = code }
        }
        return codes.0.bits + codes.1.bits <= budget ? codes : nil
    }

    // MARK: Huffman

    /// The cheapest coding of one channel's 576 quantised lines (big values, regions, count1).
    private func countBits(_ ix: UnsafeBufferPointer<Int32>) -> GranuleCode {
        var code = GranuleCode()
        let (bigEnd, zeroStart) = MP3Encoder.regionEnds(ix)
        code.bigValues = bigEnd / 2

        // count1: table A (Huffman) or B (4 bits each), plus a sign bit per ±1.
        var bitsA = 0, bitsB = 0
        var q = bigEnd
        MP3Tables.countA.lengths.withUnsafeBufferPointer { countA in
            while q < zeroStart {
                let v = abs(ix[q]), w = abs(ix[q + 1]), x = abs(ix[q + 2]), y = abs(ix[q + 3])
                let index = Int(v * 8 + w * 4 + x * 2 + y)
                let signsCount = Int(v + w + x + y)
                bitsA += Int(countA[index]) + signsCount
                bitsB += 4 + signsCount
                q += 4
            }
        }
        code.count1B = bitsB < bitsA
        let count1Bits = min(bitsA, bitsB)

        guard bigEnd > 0 else { code.bits = count1Bits; return code }

        // Units: scale factor bands clipped to the big-values end.
        var u = 0
        while u < 22 && sfb[u] < bigEnd { u += 1 }
        // Prefix sums of bits over units for every candidate table, unit by unit (`impossible`
        // from the first unit a table can't hold).
        let impossible = MP3Encoder.impossible
        let stride = MP3Encoder.prefixStride
        let n16 = MP3Encoder.smallTableCount
        prefix.withUnsafeMutableBufferPointer { prefix in
          span.withUnsafeMutableBufferPointer { span in
            spanTable.withUnsafeMutableBufferPointer { spanTable in
            unitSmall.withUnsafeMutableBufferPointer { small in
                MP3Encoder.smallPairLengths.withUnsafeBufferPointer { pairs in
                    MP3Encoder.escapeLengths.withUnsafeBufferPointer { escape in
                        MP3Encoder.candidateTable.withUnsafeBufferPointer { cands in
                            let nc = cands.count
                            for c in 0..<nc { prefix[c] = 0 }
                            for n in 0..<u {
                                let start = sfb[n], end = min(sfb[n + 1], bigEnd)
                                var m: Int32 = 0
                                for k in start..<end { m = max(m, abs(ix[k])) }
                                // Only the small tables that can hold this unit's largest value count.
                                var first = 0
                                while first < n16 && Int(m) >= MP3Encoder.smallXlen[first] { first += 1 }
                                for t in first..<n16 { small[t] = 0 }
                                var cost16 = 0, cost24 = 0, escapes = 0, signsCount = 0
                                var k = start
                                while k < end {
                                    let x = Int(abs(ix[k])), y = Int(abs(ix[k + 1]))
                                    if x != 0 { signsCount += 1 }
                                    if y != 0 { signsCount += 1 }
                                    let ex = min(x, 15), ey = min(y, 15)
                                    if x >= 15 { escapes += 1 }
                                    if y >= 15 { escapes += 1 }
                                    let pair = ex * 16 + ey
                                    cost16 += Int(escape[pair])
                                    cost24 += Int(escape[256 + pair])
                                    for t in first..<n16 { small[t] += Int(pairs[t * 256 + pair]) }
                                    k += 2
                                }
                                let mi = Int(m)
                                for c in 0..<cands.count {
                                    let cand = cands[c]
                                    let cost: Int
                                    if mi > cand.limit { cost = impossible } else {
                                        switch cand.kind {
                                        case 0: cost = 0
                                        case 1: cost = small[cand.arg] + signsCount
                                        case 2: cost = cost16 + escapes * cand.arg + signsCount
                                        default: cost = cost24 + escapes * cand.arg + signsCount
                                        }
                                    }
                                    prefix[(n + 1) * nc + c] = min(prefix[n * nc + c] + cost, impossible)
                                }
                            }
                            // The cheapest table for units a..<b, worked out once per span (the
                            // region search below asks for the same spans many times).
                            for i in 0..<(stride * stride) { span[i] = -1 }
                            func best(_ a: Int, _ b: Int) -> (bits: Int, table: Int) {
                                guard b > a else { return (0, 0) }
                                let at = a * stride + b
                                if span[at] >= 0 { return (span[at], spanTable[at]) }
                                var bits = impossible, table = 0
                                // Sums only grow and stay `impossible` once they reach it, so a span
                                // end below it means the start is too.
                                let pa = prefix.baseAddress! + a * nc, pb = prefix.baseAddress! + b * nc
                                for c in 0..<nc {
                                    let v = pb[c] - pa[c]
                                    if pb[c] < impossible && v < bits { bits = v; table = cands[c].number }
                                }
                                span[at] = bits; spanTable[at] = table
                                return (bits, table)
                            }
                            var bestBits = impossible
                            for r0 in 0..<16 {
                                for r1 in 0..<8 where r0 + r1 + 2 <= 22 {
                                    let a = min(r0 + 1, u), b = min(r0 + r1 + 2, u)
                                    let one = best(0, a), two = best(a, b), three = best(b, u)
                                    let total = one.bits + two.bits + three.bits
                                    if total < bestBits {
                                        bestBits = total
                                        code.region0 = r0; code.region1 = r1
                                        code.tables = (one.table, two.table, three.table)
                                    }
                                    if b == u { break }           // a longer region 1 changes nothing
                                }
                                if r0 + 1 >= u { break }
                            }
                            code.bits = bestBits + count1Bits
                        }
                    }
                }
            }
            }
          }
        }
        return code
    }

    /// Where big values end and where the run of zeros starts (count1 quadruples between them).
    static func regionEnds(_ ix: UnsafeBufferPointer<Int32>) -> (bigEnd: Int, zeroStart: Int) {
        var i = 576
        while i > 1 && ix[i - 1] == 0 && ix[i - 2] == 0 { i -= 2 }
        let zeroStart = i
        while i > 3 && abs(ix[i - 1]) <= 1 && abs(ix[i - 2]) <= 1 && abs(ix[i - 3]) <= 1 && abs(ix[i - 4]) <= 1 { i -= 4 }
        return (i, zeroStart)
    }

    private func writeHuffman(_ ix: [Int32], _ code: GranuleCode, to w: inout BitWriter) {
        let bigEnd = code.bigValues * 2
        let a = min(sfb[code.region0 + 1], bigEnd)
        let b = min(sfb[code.region0 + code.region1 + 2], bigEnd)
        let regions = [(0, a, code.tables.0), (a, b, code.tables.1), (b, bigEnd, code.tables.2)]
        for (start, end, number) in regions where end > start && number != 0 {
            let (table, linbits) = MP3Encoder.table(number)
            var k = start
            while k < end {
                let x = Int(abs(ix[k])), y = Int(abs(ix[k + 1]))
                let ex = linbits > 0 ? min(x, 15) : x, ey = linbits > 0 ? min(y, 15) : y
                let index = ex * table.xlen + ey
                w.put(Int(table.codes[index]), Int(table.lengths[index]))
                if linbits > 0 && x >= 15 { w.put(x - 15, linbits) }
                if x != 0 { w.put(ix[k] < 0 ? 1 : 0, 1) }
                if linbits > 0 && y >= 15 { w.put(y - 15, linbits) }
                if y != 0 { w.put(ix[k + 1] < 0 ? 1 : 0, 1) }
                k += 2
            }
        }
        // count1 runs to the last ±1 (the decoder stops when part2_3_length runs out).
        let zeroStart = ix.withUnsafeBufferPointer { MP3Encoder.regionEnds($0).zeroStart }
        var q = bigEnd
        while q < zeroStart {
            let vals = [ix[q], ix[q + 1], ix[q + 2], ix[q + 3]]
            let index = Int(abs(vals[0]) * 8 + abs(vals[1]) * 4 + abs(vals[2]) * 2 + abs(vals[3]))
            if code.count1B { w.put(15 - index, 4) }
            else { w.put(Int(MP3Tables.countA.codes[index]), Int(MP3Tables.countA.lengths[index])) }
            for v in vals where v != 0 { w.put(v < 0 ? 1 : 0, 1) }
            q += 4
        }
    }

    // MARK: Tables built once

    private enum CandidateKind { case zero, small(Int), escape16(Int), escape24(Int) }
    private struct Candidate { let number: Int; let kind: CandidateKind }

    private static let smallTables: [MP3Tables.Huffman] = [
        MP3Tables.t1, MP3Tables.t2, MP3Tables.t3, MP3Tables.t5, MP3Tables.t6, MP3Tables.t7, MP3Tables.t8,
        MP3Tables.t9, MP3Tables.t10, MP3Tables.t11, MP3Tables.t12, MP3Tables.t13, MP3Tables.t15]
    private static let smallNumbers = [1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 15]
    private static let linbits16 = [1, 2, 3, 4, 6, 8, 10, 13]      // tables 16-23
    private static let linbits24 = [4, 5, 6, 7, 8, 9, 11, 13]      // tables 24-31

    private static let candidates: [Candidate] = {
        var list = [Candidate(number: 0, kind: .zero)]
        for (i, n) in smallNumbers.enumerated() { list.append(Candidate(number: n, kind: .small(i))) }
        for (i, lb) in linbits16.enumerated() { list.append(Candidate(number: 16 + i, kind: .escape16(lb))) }
        for (i, lb) in linbits24.enumerated() { list.append(Candidate(number: 24 + i, kind: .escape24(lb))) }
        return list
    }()

    /// The candidate tables as plain values for the cost loop: kind 0 zero, 1 small (arg = index
    /// into `smallTables`), 2 table 16-23 and 3 table 24-31 (arg = linbits); `limit` = the largest
    /// value the table can code.
    private struct CandidateCost { let number: Int; let kind: Int; let arg: Int; let limit: Int }
    private static let candidateTable: [CandidateCost] = candidates.map { cand in
        switch cand.kind {
        case .zero: return CandidateCost(number: cand.number, kind: 0, arg: 0, limit: 0)
        case .small(let t): return CandidateCost(number: cand.number, kind: 1, arg: t, limit: smallTables[t].xlen - 1)
        case .escape16(let lb): return CandidateCost(number: cand.number, kind: 2, arg: lb, limit: 15 + (1 << lb) - 1)
        case .escape24(let lb): return CandidateCost(number: cand.number, kind: 3, arg: lb, limit: 15 + (1 << lb) - 1)
        }
    }
    private static let impossible = Int.max / 8
    private static let prefixStride = 23                            // up to 22 units, plus the 0 before them
    private static let smallTableCount = smallTables.count
    /// The small tables' widths, smallest first (the cost loop skips those a unit's peak outgrows).
    private static let smallXlen = smallTables.map(\.xlen)
    /// Every small table's code lengths on a 16 × 16 grid (0 outside the table, where it is never used).
    private static let smallPairLengths: [UInt8] = {
        var grid = [UInt8](repeating: 0, count: smallTables.count * 256)
        for (t, table) in smallTables.enumerated() {
            for x in 0..<table.xlen { for y in 0..<table.xlen { grid[t * 256 + x * 16 + y] = table.lengths[x * table.xlen + y] } }
        }
        return grid
    }()
    /// Tables 16 and 24's code lengths, one after the other.
    private static let escapeLengths: [UInt8] = MP3Tables.t16.lengths + MP3Tables.t24.lengths

    private static func table(_ number: Int) -> (MP3Tables.Huffman, Int) {
        if number >= 24 { return (MP3Tables.t24, linbits24[number - 24]) }
        if number >= 16 { return (MP3Tables.t16, linbits16[number - 16]) }
        return (smallTables[smallNumbers.firstIndex(of: number)!], 0)
    }

    /// Long-block scale factor band edges for 44.1, 48 and 32 kHz (Table B.8).
    private static let bandEdges: [[Int]] = [
        [0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 52, 62, 74, 90, 110, 134, 162, 196, 238, 288, 342, 418, 576],
        [0, 4, 8, 12, 16, 20, 24, 30, 36, 42, 50, 60, 72, 88, 106, 128, 156, 190, 230, 276, 330, 384, 576],
        [0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 54, 66, 82, 102, 126, 156, 194, 240, 296, 364, 448, 550, 576],
    ]

    private static let window = MP3Tables.analysisWindow
    /// M[i][k] = cos((2i + 1)(k − 16)π / 64).
    private static let matrix: [Double] = {
        var m = [Double](repeating: 0, count: 32 * 64)
        for i in 0..<32 {
            for k in 0..<64 { m[i * 64 + k] = cos(Double((2 * i + 1) * (k - 16)) * Double.pi / 64) }
        }
        return m
    }()
    /// Sine window and MDCT kernel in one table, with the scale the decoder's IMDCT expects.
    private static let mdctTable: [Double] = {
        var t = [Double](repeating: 0, count: 18 * 36)
        for m in 0..<18 {
            for k in 0..<36 {
                let w = sin(Double.pi / 36 * (Double(k) + 0.5))
                let c = cos(Double.pi / 72 * Double(2 * k + 19) * Double(2 * m + 1))
                t[m * 36 + k] = mdctScale * w * c
            }
        }
        return t
    }()
    static let mdctScale = 1.0 / 9
    private static let aliasC = [-0.6, -0.535, -0.33, -0.185, -0.095, -0.041, -0.0142, -0.0037]
    private static let aliasCS = aliasC.map { 1 / (1 + $0 * $0).squareRoot() }
    private static let aliasCA = aliasC.map { $0 / (1 + $0 * $0).squareRoot() }
}

/// Bits, most significant first; the last byte is padded with zeros.
struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private(set) var count = 0

    mutating func put(_ value: Int, _ bits: Int) {
        var n = bits
        while n > 0 {
            let at = count & 7
            if at == 0 { bytes.append(0) }
            let room = 8 - at
            let take = min(room, n)
            let chunk = (value >> (n - take)) & ((1 << take) - 1)
            bytes[bytes.count - 1] |= UInt8(chunk << (room - take))
            n -= take
            count += take
        }
    }
}

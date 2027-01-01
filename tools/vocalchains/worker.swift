import Foundation
struct Request: Codable {
    let name: String
    let rate: Double
    let block: Int
    let uneven: Bool
    let input: String
    let output: String
    let settings: [String: Double]
}
struct Reply: Codable { var latency: Int?; var error: String? }
enum WorkerError: Error { case invalid(String) }
func reject(_ message: String) throws -> Never { throw WorkerError.invalid(message) }
func runWorker(_ make: (Request) throws -> AudioProcessor) {
    let decoder = JSONDecoder(), encoder = JSONEncoder()
    while let line = readLine() {
        var result = Reply()
        do {
            let req = try decoder.decode(Request.self, from: Data(line.utf8))
            guard req.rate >= 44100 && req.rate <= 192000, req.block > 0 && req.block <= 1024 else { try reject("unsupported render format") }
            AudioRandom.fixedSeed = 0xDA_06_10
            let p = try make(req)
            let raw = try Data(contentsOf: URL(fileURLWithPath:req.input))
            guard raw.count > 0 && raw.count % 8 == 0 else { try reject("invalid stereo float file") }
            let n=raw.count/8
            var interleaved=[Float](repeating:0,count:n*2)
            _=interleaved.withUnsafeMutableBytes {raw.copyBytes(to:$0)}
            var left=[Float](repeating:0,count:n),right=left
            for k in 0..<n {left[k]=interleaved[k*2];right[k]=interleaved[k*2+1]}
            var pos=0,i=0
            let pattern=[1,31,97,256,17,64,511,1024]
            left.withUnsafeMutableBufferPointer {l in
                right.withUnsafeMutableBufferPointer {r in
                    while pos<n {
                        let size=req.uneven ? min(req.block,pattern[i%pattern.count]):req.block
                        let frames=min(size,n-pos)
                        p.process(StereoBlock(left:l.baseAddress!+pos,right:r.baseAddress!+pos,frames:frames))
                        pos+=frames;i+=1
                    }
                }
            }
            guard left.allSatisfy({$0.isFinite}) && right.allSatisfy({$0.isFinite}) else {try reject("nonfinite DSP output")}
            for k in 0..<n {interleaved[k*2]=left[k];interleaved[k*2+1]=right[k]}
            try interleaved.withUnsafeBytes {try Data($0).write(to:URL(fileURLWithPath:req.output))}
            result.latency=p.latencySamples
        } catch {result.error=String(describing:error)}
        if let bytes=try? encoder.encode(result),let response=String(data:bytes,encoding:.utf8){print(response);fflush(stdout)}
    }
}

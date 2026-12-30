// Run the app's exact small-sprite pigment function on Linux. The alpha and
// transparent outline must remain byte-wise identical at every point.
import Foundation
var checked = 0
for (w,h) in [(64,64),(128,128),(256,256),(512,512),(1024,1024)] {
    var input = [UInt8](repeating: 0, count: w*h*4)
    for i in 0..<(w*h) {
        let a = UInt8((i*31) % 256)
        input[4*i+3] = a
        input[i*4] = UInt8(Int(a)*((i*11)%256)/255)
        input[i*4+1] = UInt8(Int(a)*((i*19)%256)/255)
        input[i*4+2] = UInt8(Int(a)*((i*29)%256)/255)
    }
    let original=input
    let t=Date()
    input.withUnsafeMutableBufferPointer { CrayonFacePigment.draw($0.baseAddress!, width:w,height:h,shadow:false) }
    let ms=Date().timeIntervalSince(t)*1000
    var other=original
    other.withUnsafeMutableBufferPointer { CrayonFacePigment.draw($0.baseAddress!,width:w,height:h,shadow:false) }
    precondition(input==other && input != original)
    for i in 0..<(w*h) {
        precondition(input[i*4+3]==original[i*4+3])
        for c in 0..<3 { precondition(input[i*4+c] <= input[i*4+3]) }
        checked += 4
    }
    print("\(w)x\(h): \(String(format:"%.2f",ms))ms, deterministic, alpha intact")
}
print("\(checked) component/alpha checks passed")

// Separate original white needle on paper: its full-strength wax mark must
// remain highly distinguishable, with the original outline unchanged.
var needle: [UInt8] = [255,255,255,255, 0,0,0,0, 128,128,128,128]
needle.withUnsafeMutableBufferPointer { CrayonFacePigment.draw($0.baseAddress!, width:3,height:1,shadow:false,mark:true) }
precondition(needle[0] < 115 && needle[1] < 115 && needle[2] < 115)
precondition(needle[3]==255 && needle[7]==0 && needle[11]==128)
print("isolated white VU needle and knob pointer: legible on paper, outline preserved")

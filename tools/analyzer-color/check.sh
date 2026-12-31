#!/bin/sh
# Compile and test the real pure frequency palette and trace geometry (no mocked face math).
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo 'import Foundation'; awk '/^struct FaceInk: /,/^}/' "$root/DAWBREAKER.swiftpm/Model/NativeFace.swift"; awk '/^enum SpatialSpectrumInk /,/^}/' "$root/DAWBREAKER.swiftpm/Model/NativeFace.swift"; } > "$work/Ink.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let palette = SpatialSpectrumInk.colors
precondition(palette.count == 6 && Set(palette).count == 6)
for (i, hz) in [31.0, 100, 315, 1000, 3150, 10000].enumerated() { precondition(SpatialSpectrumInk.hz(hz) == palette[i]) }
precondition(SpatialSpectrumInk.at(-1) == palette[0] && SpatialSpectrumInk.at(1) == palette[5] && SpatialSpectrumInk.at(.nan) == palette[0])
var checks = 0
for count in [2, 7, 56, 64, 160, 240, 301] {
    for w in [19.0, 77, 300, 1024] {
        let plot = CGRect(x: 3, y: 0, width: w, height: 100)
        let points = (0..<count).map { i in CGPoint(x: plot.minX + CGFloat(i)*plot.width/CGFloat(count-1), y: sin(Double(i)*0.37)*20 + 30) }
        let rows = SpatialSpectrumInk.segments(points, plot: plot)
        precondition(rows.count == 6)
        for (i, row) in rows.enumerated() {
            precondition(row.0 == palette[i])
            let lo = plot.minX + plot.width*CGFloat(i)/6, hi = plot.minX + plot.width*CGFloat(i+1)/6
            precondition(abs(row.1.first!.x-lo) < 1e-7 && abs(row.1.last!.x-hi) < 1e-7)
            for p in row.1 {
                let index = min(count-2, max(0, Int(floor((p.x-plot.minX)/plot.width*CGFloat(count-1)))))
                let a = points[index], b = points[index+1]
                let expected = a.y + (b.y-a.y)*(p.x-a.x)/(b.x-a.x)
                precondition(abs(p.y-expected) < 1e-6, "trace geometry must match source")
                checks += 1
            }
        }
    }
}
print("Spatial spectrum: \(checks) real Swift trace coordinates verified")
SWIFT
"${SWIFTC:-swiftc}" -O "$work/Ink.swift" "$work/main.swift" -o "$work/check"
"$work/check"

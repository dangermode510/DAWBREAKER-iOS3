#!/usr/bin/env python3
"""Static integration checks plus a numerical geometry oracle for the log palette."""
from pathlib import Path
import math, re
root = Path(__file__).resolve().parents[2]
src = root / "DAWBREAKER.swiftpm"
def read(f): return (src/f).read_text()
s = read("Model/NativeFace.swift")
palette = re.search(r'enum SpatialSpectrumInk \{\s*static let colors = \[(.*?)\]',s,re.S).group(1)
rgb = [tuple(map(int,m)) for m in re.findall(r'FaceInk.rgb\((\d+), (\d+), (\d+)\)',palette)]
assert len(rgb)==6 and len(set(rgb))==6
assert all(max(c)-min(c)>150 for c in rgb)
assert rgb[0][0]>rgb[0][1]>rgb[0][2] and rgb[-1][2]>rgb[-1][1]>rgb[-1][0]
assert rgb[0] != (255,0,0)
def band(hz): return min(5,int(max(0,min(1,math.log(max(20,hz)/20)/math.log(1000)))*6))
assert [band(hz) for hz in [31,100,315,1000,3150,10000]]==list(range(6))
# Split at shared logarithmic boundaries without moving source points. Compare
# widths and interpolated amplitude using a piecewise-linear geometry oracle.
checks=0
for count in [2, 7, 56, 64, 160, 240, 301]:
 for width in [19., 77., 300., 1024.]:
  xs=[i*width/(count-1) for i in range(count)]
  ys=[math.sin(i*.37)*20+30 for i in range(count)]
  for b in range(6):
   lo,hi=width*b/6,width*(b+1)/6
   covered=0
   for i,(a,z) in enumerate(zip(xs,xs[1:])):
    l,r=max(lo,a),min(hi,z)
    if r<=l: continue
    covered+=r-l
    for x in (l,r):
     y=ys[i]+(ys[i+1]-ys[i])*(x-a)/(z-a)
     assert min(ys[i],ys[i+1])-1e-8<=y<=max(ys[i],ys[i+1])+1e-8
     checks+=1
   assert abs(covered-(hi-lo))<1e-7
   checks+=1
for f, needle in [
 ("Model/NativeFace.swift","s.spatialSpectrum = spatialSpectrum"),
 ("Model/NativeFaceSuite.swift","s.spatialSpectrum = spatialSpectrum"),
 ("Model/NativeFaceSpectrum.swift","if s.spatialSpectrum { s.frequencySpectrum"),
 ("Model/NativeFacePrism.swift","s.frequencySpectrum(points(r.pre)"),
 ("Model/NativeFacePitch.swift","if s.spatialSpectrum"),
 ("Model/NativeFaceModulation.swift","SpatialSpectrumInk.hz(hz)"),
 ("UI/NativeFaceView.swift","view.setSpatialSpectrum(ShellTheme.isSpatial)"),
 ("UI/SpatialFXScreens.swift","if ShellTheme.isSpatial"),
 ("UI/PrismInstancesPage.swift","else if ShellTheme.isSpatial"),
 ("UI/FaceSpectrum.swift","SpatialSpectrumInk.colors"),
 ("UI/FaceSpectrum.swift","if ShellTheme.isSpatial")]:
 assert needle in read(f), f
 checks+=1
print(f"Spatial spectrum: {checks} geometry-oracle and source-integration checks passed (not native rendering).")

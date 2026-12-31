"""Native source wiring + conservative paper/text contrast. Not a native screenshot test."""
from pathlib import Path
root = Path(__file__).resolve().parents[2] / "DAWBREAKER.swiftpm"
bk = root / "Stock/BreakBoss"
checks = 0
def has(file, needles):
    global checks
    source = file.read_text()
    for needle in needles:
        assert needle in source, (file.name, needle)
        checks += 1

has(bk/"BBFaceplateView.swift", [r".environment(\.bbCrayon, controller.isPlugin && palette.crayon)", "if controller.isPlugin && palette.crayon", "PadEditorView(controller:", "LoopEditorView(controller:", "ExportView(controller:"])
has(bk/"BBBKHardware.swift", ["static let defaultValue = false", "crayon: Bool = false", "graphStyle: true, crayon: true", "CrayonFacePaper()", "CrayonFaceEdge(corner: corner)", ".allowsHitTesting(false)", "var wellInk: Color"])
has(bk/"BBEditorViews.swift", ["BKMenuPalette.graphite(controller.faceKey, crayon: crayon)", "PadSoundBody(palette: palette)", "struct LoopEditorView", "crayon ? BBCrayonMaterial.inset", "controller.toggleStep(loop: loop, pad: row, step: step)", "struct ExportView", ".scrollContentBackground(crayon ? .hidden : .automatic)", ".preferredColorScheme(crayon ? .light : .dark)"])
has(bk/"BreaKingGraphFace.swift", ["BBCrayonMaterial.pigment(controller.faceKey)", "BBCrayonPlate(", "CrayonFacePaper()", "ScopeView(controller:", "PadView(controller:"])
has(bk/"BBMenuView.swift", ["BKMenuPalette.graphite(finish, crayon: crayon)", "palette.wellInk"])
has(bk/"BBPadSoundPanel.swift", ["palette.wellInk", "BBCrayonPlate(corner: 5)", "crayon ? .round : .butt"])
has(bk/"BBHardwareMenu.swift", ["BBCrayonPlate(corner: 14)", "BBCrayonPlate(corner: 7", "struct KitBrowserPanel", "struct PatternBrowserPanel", "BBCrayonMaterial.pigment(finish)", "crayon ? BBCrayonMaterial.ink"])
has(bk/"BBScopeAndPads.swift", ["let paper = graphStyle && crayon", "ctx.stroke(path, with: .color(pigment)", "paper ? BBCrayonMaterial.ink", "crayon ? BBCrayonMaterial.pigment(controller.faceKey)", "controller.padDown(pad, velocity: velocity, held: true)", "controller.padRelease(pad)", "handleDrop(providers)"])
has(root/"UI/BassTunerFace.swift", ["CrayonFacePaper()", "CrayonFaceEdge(corner: 8)", "private var centeredInk", "private var offInk", "instance.load(url", "measurementPlate"])
has(root/"UI/CrayonFaceArt.swift", ['!name.lowercased().contains("ms26")'])
has(root/"Model/CrayonThemeAccess.swift", ["verified && productID == Self.productID && nonConsumable && !revoked && !upgraded", "debugBuild || verifiedSandbox", "transaction.environment == .sandbox", "Transaction.currentEntitlements", "case .verified(let transaction)", "transaction.productType == .nonConsumable"])
def rgb(h): return tuple(int(h[i:i+2],16)/255 for i in (0,2,4))
def lum(c): return sum(w*(v/12.92 if v<=.04045 else ((v+.055)/1.055)**2.4) for v,w in zip(c,(.2126,.7152,.0722)))
def mix(a,b,t): return tuple(x*(1-t)+y*t for x,y in zip(a,b))
paper=(.98,.93,.84)
grain=mix(paper,(.5,.3,.14),.09)
ink=(.26,.16,.28)
muted=rgb("675064")
inset=rgb("EDDDC1")
pigments=[rgb(x) for x in ("A62A36","A34015","805300","086879")]
for background in [paper,grain,inset]:
    for fg in [ink,muted,*pigments,(.13,.39,.20),(.53,.29,.02)]:
        contrast=(lum(background)+.05)/(lum(fg)+.05)
        assert contrast>=4.5, (background,fg,contrast)
        checks+=1
for p in pigments:
    # Actual 18% selected buttons, using dark ink rather than accent text over accent tint.
    for fg in [ink]:
        contrast=(lum(mix(grain,p,.18))+.05)/(lum(fg)+.05)
        assert contrast>=4.5, contrast
        checks+=1
print(f"Crayon stock face source bindings and paper contrast: {checks} checks passed")

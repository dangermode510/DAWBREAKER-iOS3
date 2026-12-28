#!/bin/sh
# Offline User Manual: same shipped PDF; actual Foundation bundle lookup in both
# resource layouts, a real SwiftPM resource build, Xcode generator copy, UI routing.
# UIKit/PDFKit rendering and the actual native Settings gesture need iPad validation.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
app="$root/DAWBREAKER.swiftpm"
pdf="$app/Resources/DAWBREAKER-User-Manual.pdf"
swiftc=${1:-${SWIFTC:-swiftc}}
swift="$(dirname "$(command -v "$swiftc")")/swift"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 - "$root" "$pdf" "$work" <<'PY'
import hashlib, pathlib, re, shutil, subprocess, sys
root, pdf, work = map(pathlib.Path, sys.argv[1:])
raw = pdf.read_bytes()
# Exact PDF supplied by the owner for this edition (including its provenance manifest).
assert len(raw) == 273451
assert hashlib.sha256(raw).hexdigest() == 'ec4d7ed9f22b4b2047c5c974094731b94868b8c48c9eb56a2f685398202735db'
assert raw.startswith(b'%PDF-') and raw.rstrip().endswith(b'%%EOF')
assert len(re.findall(rb'/Type\s*/Page\b', raw)) == 76
assert len(re.findall(rb'/Subtype\s*/Link\b', raw)) == 42
assert b'/JavaScript' not in raw and b'/OpenAction' not in raw and b'/URI' not in raw
print('User Manual: exact 76-page PDF and 42 internal links verified')

app = root/'DAWBREAKER.swiftpm'
settings = (app/'UI/SettingsWindow.swift').read_text()
assert 'case .general: ProjectGeneralPane(close:' in settings
pane = (app/'UI/SettingsProjectPanes.swift').read_text().split('struct ProjectGeneralPane:',1)[1].split('struct ProjectAudioPane:',1)[0]
assert 'SettingsRow(title: "DAWBREAKER User Manual", subtitle: "Offline PDF", last: true)' in pane
assert 'HardwareKey(title: "READ", icon: "book", height: 44) { showingManual = true }' in pane
assert '.fullScreenCover(isPresented: $showingManual) { UserManualReader() }' in pane
reader = (app/'UI/UserManualReader.swift').read_text()
assert '.onAppear {' in reader and reader.index('guard !didLoad') < reader.index('UserManualResource.url()')
assert 'PDFDocument(url: url)' in reader and 'pdf.pageCount > 0' in reader
assert 'displayMode = .singlePageContinuous' in reader and 'displayDirection = .vertical' in reader
assert 'view.autoScales = true' in reader and 'view.document = document' in reader
assert 'name: "Zoom out") { controls.zoomOut() }' in reader and 'name: "Zoom in") { controls.zoomIn() }' in reader
assert 'HardwareKey(title: "DONE", height: 44) { dismiss() }' in reader
assert '.keyboardShortcut(.cancelAction)' in reader and 'manual is unavailable in this build' in reader
update = reader.split('func updateUIView',1)[1]
assert 'view.document =' not in update and 'scaleFactor =' not in update and 'autoScales =' not in update
assert not re.search(r'\b(?:URLSession|WKWebView|Session|FileManager)\b|import WebKit|openURL', reader)
assert 'resources: [.process("Resources")]' in (app/'Package.swift').read_text()
spec = (root/'xcode/project.yml').read_text()
assert re.search(r'- path: build/app/Resources\s+buildPhase: resources', spec)

# Test the actual Xcode generator in an isolated tiny source tree, not a hand-written
# substitute copy or the large production resource set.
fixture = work/'generator'
for rel in ['xcode/generate.py', 'DAWBREAKER.swiftpm/Package.swift', 'DAWBREAKER.swiftpm/Info.plist',
            'DAWBREAKER.swiftpm/Model/UserManualResource.swift', 'DAWBREAKER.swiftpm/UI/UserManualReader.swift',
            'DAWBREAKER.swiftpm/UI/SettingsProjectPanes.swift', 'DAWBREAKER.swiftpm/Resources/DAWBREAKER-User-Manual.pdf']:
    target = fixture/rel
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(root/rel, target)
subprocess.run([sys.executable, str(fixture/'xcode/generate.py')], cwd=fixture, check=True)
generated = fixture/'xcode/build/app'
assert (generated/'Resources/DAWBREAKER-User-Manual.pdf').read_bytes() == raw
for rel in ['Model/UserManualResource.swift','UI/UserManualReader.swift','UI/SettingsProjectPanes.swift']:
    assert (generated/'Sources'/rel).read_bytes() == (app/rel).read_bytes()
print('Xcode generator: actual offline PDF bytes and all Swift entry points copied')
PY

"$swiftc" -frontend -parse "$app/UI/SettingsProjectPanes.swift" "$app/UI/UserManualReader.swift" "$app/Model/UserManualResource.swift"

cat > "$work/main.swift" <<'SWIFT'
import Foundation

let fm = FileManager.default
let pdf = URL(fileURLWithPath: CommandLine.arguments[1])
let work = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let bytes = try Data(contentsOf: pdf)
func bundle(_ name: String, nested: Bool, hasManual: Bool) throws -> Bundle {
    let base = work.appendingPathComponent(name + ".bundle", isDirectory: true)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": "manual.fixture." + name, "CFBundleName": name, "CFBundlePackageType": "BNDL"]
    let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try plist.write(to: base.appendingPathComponent("Info.plist"))
    let resources = nested ? base.appendingPathComponent("Resources", isDirectory: true) : base
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)
    if hasManual {
        try bytes.write(to: resources.appendingPathComponent("DAWBREAKER-User-Manual.pdf"))
    }
    guard let bundle = Bundle(url: base) else { fatalError("Cannot make fixture bundle " + name) }
    return bundle
}
func verify(_ bundle: Bundle) throws {
    guard let url = UserManualResource.url(in: [bundle]) else { fatalError("Missing bundled manual") }
    precondition(url.isFileURL)
    let actual = try Data(contentsOf: url)
    precondition(actual == bytes)
}
let flat = try bundle("Flat", nested: false, hasManual: true)
let nested = try bundle("Nested", nested: true, hasManual: true)
let missing = try bundle("Missing", nested: false, hasManual: false)
try verify(flat)
try verify(nested)
precondition(UserManualResource.url(in: [missing]) == nil)
precondition(UserManualResource.url(in: []) == nil)
let recovered = UserManualResource.url(in: [missing, flat])
precondition(recovered == UserManualResource.url(in: [flat]))
print("Foundation bundle resolver: flat, Resources subdirectory, absent and fallback cases pass")
SWIFT
"$swiftc" -module-cache-path "$work/module-cache" "$app/Model/UserManualResource.swift" "$work/main.swift" -o "$work/lookup"
"$work/lookup" "$pdf" "$work"

spm="$work/package"
mkdir -p "$spm/Sources/ManualFixture/Resources"
cp "$app/Model/UserManualResource.swift" "$spm/Sources/ManualFixture/"
cp "$pdf" "$spm/Sources/ManualFixture/Resources/"
cat > "$spm/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "ManualFixture", targets: [
    .executableTarget(name: "ManualFixture", resources: [.process("Resources")])
])
SWIFT
cat > "$spm/Sources/ManualFixture/main.swift" <<'SWIFT'
import Foundation
let source = URL(fileURLWithPath: CommandLine.arguments[1])
guard let url = UserManualResource.url(), url.isFileURL else { fatalError("SwiftPM resource missing") }
let packaged = try Data(contentsOf: url)
let original = try Data(contentsOf: source)
precondition(packaged == original)
print("SwiftPM Bundle.module: real copied offline PDF matches original bytes")
SWIFT
"$swift" run --package-path "$spm" --scratch-path "$work/spm-build" ManualFixture "$pdf"
echo "User Manual: PASS (native PDFKit rendering requires iPad)"

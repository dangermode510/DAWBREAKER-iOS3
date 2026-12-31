#!/bin/sh
# Automatic analysis of incoming audio, on Linux (no Xcode):
#   1. the files it adds or touches parse (swiftc -parse);
#   2. the rules (Model/AutoAnalysis.swift) and scale detection (Engine/ScaleDetect.swift) run
#      their self-test lines (Tests/AutoAnalysisSelfTest.swift);
#   3. source rules: every way audio comes in is analysed (Files and Library drops through
#      processNewAudio, Library imports, songs as they open); the analysis never runs on the
#      main thread or the audio thread; Stem Separation goes through the cache; the region menu's
#      detectors read the automatic result first; the readouts watch only the analysis center.
# Usage: tools/autoanalysis/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

# 1. Syntax
for f in Engine/HeldKeys.swift Model/AutoAnalysis.swift Model/AudioAnalysisCenter.swift Model/Session+AutoAnalysis.swift Engine/ScaleDetect.swift \
         Engine/AudioAnalysis.swift Engine/StemSeparator.swift Engine/StemSeparatorAI.swift Engine/VocalSeparatorAI.swift Engine/VocalSeparation.swift Model/ClipAnalysis.swift \
         Model/AudioExtraction.swift Model/Session+Files.swift Model/LibraryFavorites.swift Model/Settings.swift \
         UI/AutoAnalysisViews.swift UI/LibraryPages.swift UI/TracksRegionView.swift UI/SettingsAppPanes.swift \
         UI/SettingsProjectPanes.swift Tests/AutoAnalysisSelfTest.swift Model/Regions.swift Model/Session+BounceInPlace.swift \
         Model/Session+Record.swift Model/Session+Flashback.swift Model/Session+Tracks.swift Model/Session+SampleReference.swift \
         Model/Session+ProjectPackage.swift Model/Session+AudioClipMenu.swift Model/Session+SpectralEdit.swift \
         Model/AudioEditing.swift Model/LibraryLinks.swift Tests/SampleReferenceSelfTest.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 2. The rules, run
{ echo "import Foundation"; awk '/^struct MusicalKey: /,/^}/' "$app/Model/Project.swift"; } > "$work/key.swift"
if "$swiftc" -O "$app/Engine/HeldKeys.swift" "$app/Model/AutoAnalysis.swift" "$app/Engine/ScaleDetect.swift" "$app/Model/Scales.swift" "$work/key.swift" \
     "$app/Tests/AutoAnalysisSelfTest.swift" "$here/main.swift" -o "$work/autoanalysis" > "$work/build.log" 2>&1; then
  if "$work/autoanalysis"; then ok; else bad "self-test lines failed"; fi
else
  bad "self-test does not build"; head -30 "$work/build.log"
fi

# 3. Source rules
has() { grep -q -- "$2" "$app/$1"; }
files=$app/Model/Session+Files.swift
if has Model/Session+Files.swift 'processNewAudio(regionIDs: \[region.id\])' \
   && has Model/Session+Files.swift 'processNewAudio(regionIDs: regions.map(\\.id))'; then ok; else bad "both arrangement imports must go through processNewAudio"; fi
# New audio never changes the song: no tempo or key edit in the automatic path.
if grep -q 'p.tempo = \|p.key.root = ' "$app/Model/Session+AutoAnalysis.swift"; then bad "automatic analysis must never change the song's tempo or key"; else ok; fi
if has Model/ClipAnalysis.swift 'self?.autoAnalyse(regionID: rid'; then ok; else bad "processNewAudio must analyse every new region (not only with Smart Tempo)"; fi
if has Model/LibraryFavorites.swift 'AudioAnalysisCenter.shared.analyse'; then ok; else bad "Library imports must be analysed"; fi
if has Model/Session+Files.swift 'autoAnalyseSong()'; then ok; else bad "an opened song must get readouts for its clips"; fi
if has Model/ClipAnalysis.swift 'AudioAnalysisCenter.shared.analyse(clipFileURL(clip), urgent: true)'; then ok; else bad "the region menu's detectors must read the automatic result first"; fi
if has Model/Session+AutoAnalysis.swift 'AudioAnalysisCenter.shared.stems(for: url,'; then ok; else bad "Stem Separation must go through the analysis cache"; fi
if grep -q 'DemucsStems.separate\|StemSeparator.separate' "$app/Model/AudioExtraction.swift"; then bad "AudioExtraction must not split stems itself any more"; else ok; fi
if has Model/AudioAnalysisCenter.swift 'qos: .utility' && ! grep -q 'DispatchQueue.main.async {[^}]*detect(' "$app/Model/AudioAnalysisCenter.swift"; then ok; else bad "analysis runs on its utility queue"; fi
if has Model/AudioAnalysisCenter.swift 'keepGoing: keepGoing'; then ok; else bad "splits must be pausable and cancellable"; fi
# The stem and vocal models load only while stems are split, never at launch, import or analysis.
if [ "$(grep -rl 'loader\.model(' "$app" --include=*.swift | sed "s#$app/##" | sort | tr '\n' ' ')" = "Engine/StemSeparatorAI.swift Engine/VocalSeparatorAI.swift " ]; then ok; else bad "only Stem Separation may load the AI models"; fi
if has Engine/StemSeparatorAI.swift 'defer { loader.unload(); cpuLoader.unload() }'; then ok; else bad "the AI model must be let go after each split"; fi
if has UI/AutoAnalysisViews.swift '@ObservedObject private var center = AudioAnalysisCenter.shared' && ! grep -q 'EnvironmentObject var session' "$app/UI/AutoAnalysisViews.swift"; then ok; else bad "readouts watch only the analysis center"; fi
if has Model/AutoAnalysis.swift '?? .onRequest'; then ok; else bad "Automatic Stems defaults to Only When Asked"; fi
if has Model/Settings.swift 'var flexMode: FlexMode = .flexOnSmartTempoOff'; then ok; else bad "Smart Tempo stays off unless switched on"; fi

if has Model/Regions.swift 'var stemOrigin: StemOrigin?' \
   && has Model/Session+SampleReference.swift 'clip.stemOrigin = .imported' \
   && has Model/Session+Record.swift 'stemOrigin: .recorded' \
   && has Model/Session+Flashback.swift 'stemOrigin: .recorded' \
   && has Model/Session+AutoAnalysis.swift 'clip.stemOrigin = .stem'; then ok; else bad "all file creation paths must stamp provenance"; fi
if has Model/Session+BounceInPlace.swift 'stemOrigin: .bounced' \
   && has Model/Session+BounceInPlace.swift 'precacheBackgroundStems(clipFileURL(file.clip), eligible: file.clip.allowsBackgroundStems)' \
   && has Model/Session+Tracks.swift 'clip.stemOrigin = .bounced'; then ok; else bad "successful bounce/commit audio must qualify and prepare its stem cache"; fi
if has Model/Session+AutoAnalysis.swift 'backgroundStemEligible: clip.allowsBackgroundStems' \
   && has Model/Session+AutoAnalysis.swift 'precacheBackgroundStems(url, eligible: clip.allowsBackgroundStems)' \
   && has Model/AudioAnalysisCenter.swift 'backgroundStemEligible: Bool = false' \
   && has Model/AudioAnalysisCenter.swift 'queue.addBackgroundStems'; then ok; else bad "imports, project recalls and detector-only calls must route through eligibility"; fi
if has Model/LibraryFavorites.swift 'backgroundStemEligible: true' \
   && has Model/LibraryLinks.swift 'backgroundStemEligible: true' \
   && has Model/Session+AudioClipMenu.swift 'backgroundStemEligible: eligible'; then ok; else bad "Library ingress must distinguish imported sounds from Add to Library"; fi
if has Model/Session+AudioClipMenu.swift 'c.stemOrigin = job.clip.effectiveStemOrigin' \
   && has Model/Session+SpectralEdit.swift 'c.stemOrigin = clip.effectiveStemOrigin' \
   && has Model/AudioEditing.swift 'clip.stemOrigin = source.effectiveStemOrigin' \
   && has Model/ClipAnalysis.swift 'stretched.stemOrigin = original.effectiveStemOrigin'; then ok; else bad "audio edits must preserve provenance"; fi

# Refined vocals must replace actual playback, never just the saved filename. Check
# asynchronous preparation, validation/installation, quiet history patch, and graph order.
if python3 - "$app" <<'PYTHON'
import pathlib, sys
app = pathlib.Path(sys.argv[1])
s = (app / 'Model/Session+AutoAnalysis.swift').read_text()
assert 'let projectID = project.id' in s.split('private func awaitBetterVocals',1)[1].split('private func swapInBetterVocals',1)[0] and 'guard let self, self.project.id == projectID, better != nil' in s, 'vocal pass must keep its own project identity'
s = s.split('private func swapInBetterVocals',1)[1].split('static func stemColor',1)[0]
order = ['DispatchQueue.global', 'AudioClipStore.describe', 'acceptsMedia', 'AudioClipStore.sourceIdentity',
         'AudioClipStore.decode', 'DispatchQueue.main.async', 'self.project.id == projectID', 'self.store.audioFolder == audioFolder', 'engine.sampleRate == rate',
         'refinementTarget.accepts($0.refinementTarget)', 'engine.clips.installPrepared', 'changeClipsQuietly', 'engine.apply(self.project)']
assert all(x in s for x in order), 'stem swap missing preparation/graph stage'
assert [s.index(x) for x in order] == sorted(s.index(x) for x in order), 'unsafe stem publication order'
assert 'clips.forget' not in s, 'old playback must not be discarded before prepared replacement'
assert 'item.target.accepts(p.audioClips[i].refinementTarget)' in s, 'historical edits must preserve other source variants'
assert 'p.audioClips[i].fileName = item.name' in s, 'quiet swap must update actual file'
history = (app / 'Model/Session+SampleReference.swift').read_text().split('func changeClipsQuietly',1)[1].split('return true',1)[0]
assert 'history.patchAll(fill)' in history and 'structureVersion += 1' in history, 'undo/redo and waveform refresh must remain wired'
PYTHON
then ok; else bad "refined stem graph and history handoff"; fi

echo "autoanalysis: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

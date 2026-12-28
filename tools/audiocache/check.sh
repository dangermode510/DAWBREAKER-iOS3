#!/bin/sh
# Production source cache + audio pitch worker, with only the AVFoundation decoder substituted
# on Linux; actual WAV decode is covered in SampleReferenceSessionSelfTest on iPad.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
    echo 'import Foundation'
    awk '/^final class ClipBuffer/,/^}/' "$app/Engine/AudioClips.swift"
    awk '/^final class AudioClipStore/{p=1} p && /    \/\/\/ Reads a file with AVAudioFile/{exit} p{print}' "$app/Engine/AudioClips.swift"
    cat <<'EOF'
    static func decode(_ url: URL, to rate: Double, toFile: Bool = false) -> ClipBuffer? {
        fatalError("Linux harness must inject a deterministic decoder")
    }
}
EOF
    awk '/^struct ClipSource: /,/^}/' "$app/Model/Regions.swift"
    echo 'struct AudioClip { let id: UUID; let fileName: String; let source: ClipSource? }'
    # Existing Arrangement renderer, unmodified, used as a short-clip algorithm parity oracle.
    echo 'enum AudioClipEdits {'
    awk '/^    static func pitchShifted\(/{p=1} p{print} p&&/^    }$/{exit}' "$app/Model/AudioClipEdits.swift"
    echo '}'
} > "$work/cache.swift"
"$swiftc" -O -swift-version 5 -module-name AudioCacheCheck -o "$work/check" "$work/cache.swift" "$here/main.swift" \
 "$app/Engine/MasterPitchCache.swift" "$app/Engine/ClipMemory.swift" "$app/Engine/WavePeaks.swift" \
 "$app/Engine/TransientDetector.swift" "$app/Engine/StretchEngine.swift"
"$work/check"
python3 "$here/wiring.py"

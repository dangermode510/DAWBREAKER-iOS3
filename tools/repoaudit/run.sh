#!/usr/bin/env bash
# Shard the full Linux audit without swallowing failure exit codes.
set -euo pipefail
cd "$(dirname "$0")/../.."
scope="${1:-focus}"; shard="${2:-0}"; shards="${3:-16}"
[[ "$scope" == focus || "$scope" == full ]] || exit 2
[[ "$shard" =~ ^[0-9]+$ && "$shards" =~ ^[1-9][0-9]*$ && "$shard" -lt "$shards" ]] || exit 2
if [[ "$scope" == full ]]; then
    mapfile -t scripts < <({ find tools -mindepth 2 -maxdepth 2 -type f -name check.sh; printf '%s\n' tools/cliptrim/grabbers.sh tools/windowisolation/b-plugin-toggle.sh; } | LC_ALL=C sort)
else
    dirs=(livebypass sendblend signalflow rackorder scopefeed native-midi-faces memory dspsession isolation midifx rtaudit optical vintageeq vintagecomp platinum vocalchains windowsize renderhold vcaautomation qsfreeze trackcolors chordassist rollselect names pluginfaces groovepool consoleeface trackpad samplereference)
    scripts=(); for d in "${dirs[@]}"; do scripts+=("tools/$d/check.sh"); done
fi
printf 'Inventory: %s; %s shard %s/%s\n' "${#scripts[@]}" "$scope" "$shard" "$shards"
mkdir -p "${RUNNER_TEMP:-/tmp}/repo-audit"
bad=0
for i in "${!scripts[@]}"; do
    (( i % shards == shard )) || continue
    script="${scripts[i]}"
    case "$script" in
        tools/samplelinkwav/check.sh) echo "AUDIT SKIP $script: needs macOS AVFoundation and ffmpeg"; continue ;;
        tools/skills/check.sh) echo "AUDIT SKIP $script: publisher-tree provenance, not runtime"; continue ;;
        tools/knobtaper/check.sh|tools/soundlock/check.sh) echo "AUDIT DELEGATED $script: independent family jobs"; continue ;;
    esac
    echo "::group::$script"
    log="${RUNNER_TEMP:-/tmp}/repo-audit/${script//\//_}.log"; status=0
    if [[ "$script" == tools/consoleeface/check.sh ]]; then
        baseline=f967e575e46f63b33c34766355ff33ef1505355a
        if ! git cat-file -e "$baseline^{commit}" 2>/dev/null; then git fetch --depth=1 origin "$baseline" || status=$?; fi
    fi
    if (( status == 0 )); then timeout --kill-after=30s 1800s bash "$script" > "$log" 2>&1 || status=$?; fi
    if (( status )); then
        [[ ! -f "$log" ]] || tail -150 "$log"
        echo "AUDIT FAIL $script exit=$status"; bad=1
    else
        tail -12 "$log"; echo "AUDIT PASS $script"
    fi
    echo "::endgroup::"
done
exit "$bad"

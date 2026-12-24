#!/bin/bash
# Reruns every simulation behind ../Weights.lua and saves the numbers in results/<commit>.txt.
#
#   ./simulate.sh            the pinned simulator version below, to reproduce the current weights
#   ./simulate.sh latest     the newest version, for after a game patch
#   ./simulate.sh <commit>   any other version, by full commit id
#
# The random seed is fixed, so the same version gives the same numbers. After a patch, wait for WoWSims to update, run
# "latest", and compare: diff results/<old>.txt results/<new>.txt. Then edit ../Weights.lua by hand and update PINNED.
# Which numbers each weight comes from is in the comments there.
#
# Needs git, go and python3. Everything else goes in a temporary folder that is removed afterwards.
set -euo pipefail

REPO=https://github.com/wowsims/forever
PINNED=415a757724d43460a84c04836807abe929685cd1

tools=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

commit=${1:-$PINNED}
if [ "$commit" = latest ]; then
    commit=$(git ls-remote "$REPO" HEAD | cut -f1)
fi

echo "Getting simulator version $commit..."
git init -q "$work/sim"
cd "$work/sim"
git fetch -q --depth 1 "$REPO" "$commit"
git checkout -q FETCH_HEAD

echo "Building..."
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install -q --disable-pip-version-check grpcio-tools
GOBIN="$work/bin" go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.12
PATH="$work/bin:$PATH" "$work/venv/bin/python" -m grpc_tools.protoc -I=./proto \
    --go_opt=Mgoogle/protobuf/descriptor.proto=google.golang.org/protobuf/types/descriptorpb \
    --go_out=./sim/core proto/*.proto

mkdir sim/meleeep
cp "$tools/mage_ep_test.go" sim/mage/
cp "$tools/restoration_shaman_ep_test.go" sim/shaman/restoration/
cp "$tools/melee_ep_test.go" sim/meleeep/

out="$work/results.txt"
{
    echo "WoWSims Forever $commit ($(git log -1 --format=%cs))"
    echo
    echo "Weights WoWSims publishes (hit, crit, haste and expertise are per rating point, not per 1%)"
    grep -h "_RATING_PER_.*PERCENT = " ui/sim/constants/mechanics.ts | sed 's/^export const /  /'
    awk '/^export const UnsealedWrathEpWeights/,/^\);/' ui/specs/paladin/retribution/presets.ts
    awk '/^export const PreRaidEpWeights/,/^\);/' ui/specs/shaman/enhancement/presets.ts
} > "$out"

run() {
    echo "Simulating $2..."
    if ! go test -tags with_db "$1" -run "$2" -count=1 -v -timeout 60m > "$work/log" 2>&1; then
        cat "$work/log" >&2
        exit 1
    fi
    grep -Ev '^(===|---|PASS|ok )| iterations took ' "$work/log" >> "$out"
}
run ./sim/mage TestMageEp
run ./sim/meleeep TestRetributionEp
run ./sim/meleeep TestEnhancementEp
run ./sim/shaman/restoration TestRestorationEp

mkdir -p "$tools/results"
cp "$out" "$tools/results/${commit:0:7}.txt"
echo "Saved $tools/results/${commit:0:7}.txt"

#!/bin/sh
# SPDX-License-Identifier: MIT
# record.sh [CASES...]: run t/gnu/run.py record in the Debian 13 reference image and write each CASES file's .golden
# beside it (default: every t/gnu/*.cases). Needs rootless podman and the image (IMAGE, default localhost/appu-vtree-test:2).
H=$(cd "$(dirname "$0")" && pwd); IMAGE=${IMAGE:-localhost/appu-vtree-test:2}
# everything is written below GNU_WORK (default build/gnu-work) and nothing is removed: delete it by hand when done
G=${GNU_WORK:-$H/../../build/gnu-work}; mkdir -p "$G" || exit 2; W=$(mktemp -d "$G/rec.XXXXXX") || exit 2
[ $# -gt 0 ] || set -- "$H"/*.cases
for c in "$@"; do
  b=$(basename "$c" .cases); cp "$c" "$W/$b.cases" || exit 2
  podman run --rm --network none --userns=keep-id --security-opt label=disable -e TMPDIR=/w -e GNU_WORK=/w -v "$H:/t:ro" -v "$W:/w" \
    -w /w "$IMAGE" python3 -I /t/run.py record "/w/$b.cases" "/w/$b.golden" || exit 1
  cp "$W/$b.golden" "$H/$b.golden" && echo "recorded $H/$b.golden"
done

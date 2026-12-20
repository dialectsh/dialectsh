#!/bin/sh
# SPDX-License-Identifier: MIT
# t/repro.sh [build.sh flags]: is the release build reproducible? Builds build/dialectsh twice (DSH_RELEASE=1) from
# copies of this tree (proto/ and third_party/, working tree as it is, without build output) in two directories of
# different depth, one after the other, under a different umask, locale and TZ, then compares the two binaries byte
# by byte. Flags go to both builds (t/repro.sh -static for the static musl binary). CC, HOSTCC and OPT are passed on.
# Not part of t/check.sh: two full builds take minutes. Prints "ok repro SHA256" or "BAD repro" and the ELF sections
# that differ (with objcopy, when there is one). Status 0 when identical, 1 when not, 2 when a build failed.
# Alpine (musl, static), as the public CI's alpine job, in rootless podman from the top of the repository:
#   podman run --rm -v "$PWD":/src:ro alpine:3.22 sh -c 'apk add -q build-base linux-headers &&
#     cp -a /src /w && sh /w/proto/t/repro.sh -static'
set -u
P=$(cd "$(dirname "$0")/.." && pwd) || exit 2
W=$(mktemp -d) || exit 2
trap 'rm -rf "$W"' EXIT HUP INT TERM
ulimit -v 4000000 2>/dev/null; ulimit -u 9000 2>/dev/null
# one build: copy to DIR, build there with umask UM, locale LOC and TZ ZONE
one() {
  d=$1 um=$2 loc=$3 zone=$4; shift 4
  mkdir -p "$d" && cp -R "$P" "$d/proto" && cp -R "$P/../third_party" "$d/third_party" || return 2
  for b in "$d"/proto/build*; do [ ! -d "$b" ] || rm -rf "$b"; done
  (cd "$d/proto" && umask "$um" && env LANG="$loc" LC_ALL="$loc" TZ="$zone" DSH_RELEASE=1 nice -n 10 ./build.sh "$@") \
    > "$d/build.log" 2>&1 || { echo "BAD repro: the build in $d failed:"; tail -n 5 "$d/build.log"; return 2; }
}
one "$W/a" 022 C UTC "$@" || exit 2
one "$W/second/build/in/a/deeper/directory" 077 C.UTF-8 Pacific/Kiritimati "$@" || exit 2
A=$W/a/proto/build/dialectsh B=$W/second/build/in/a/deeper/directory/proto/build/dialectsh
if cmp -s "$A" "$B"; then
  s=$( (sha256sum "$A" || shasum -a 256 "$A") 2>/dev/null | cut -d' ' -f1)
  echo "ok repro ${s:-identical} ($(wc -c < "$A") bytes)"; exit 0
fi
echo "BAD repro: the two release binaries differ ($(cmp -l "$A" "$B" 2>/dev/null | wc -l) bytes)"
if command -v objcopy >/dev/null 2>&1 && command -v readelf >/dev/null 2>&1; then
  for s in $(readelf -SW "$A" | sed -n 's/^ *\[ *[0-9]*\] \(\.[^ ]*\) .*/\1/p'); do
    rm -f "$W/sa" "$W/sb" "$W/oa" "$W/ob"
    # a section without contents (.bss) or one objcopy will not dump (.symtab) writes no file: skipped
    objcopy --dump-section "$s=$W/sa" "$A" "$W/oa" 2>/dev/null && [ -f "$W/sa" ] || continue
    objcopy --dump-section "$s=$W/sb" "$B" "$W/ob" 2>/dev/null && [ -f "$W/sb" ] || { echo "  $s: only in the first"; continue; }
    cmp -s "$W/sa" "$W/sb" || echo "  $s differs"
  done
fi
exit 1

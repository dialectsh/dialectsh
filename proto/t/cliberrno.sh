#!/bin/sh
# SPDX-License-Identifier: MIT
# errno means something only after a call that failed: t/cliberrno.sh [dsh]. Bionic's stdio leaves ENOTTY behind at a clean
# end of /dev/null, and grep and md5sum -c took it for a read error. t/cliberrno.c, preloaded, does the same on glibc;
# without a C compiler, or with a binary it cannot reach (static, another C library), the cases are skipped. MIT
H=$(cd "$(dirname "$0")" && pwd); D=$(realpath "${1:-$H/../build/dsh}"); bad=0
T=$(mktemp -d) && cd "$T" || exit 1
trap 'cd /; rm -rf "$T"' 0
${CC:-cc} -shared -fPIC -o errno.so "$H/cliberrno.c" -ldl 2>/dev/null || { echo "skip no C compiler"; exit 0; }
CLIBERRNO_MARK=$T/mark LD_PRELOAD=$T/errno.so "$D" --applet grep x /dev/null >/dev/null 2>&1
[ -e mark ] || { echo "skip the binary does not read through __uflow"; exit 0; }
# c STATUS OUTPUT NAME ARG...: the utility on an empty standard input
c() {
  want="$1 $2"; shift 2
  got=$(LC_ALL=C TZ=UTC LD_PRELOAD=$T/errno.so "$D" --applet "$@" 2>&1 < /dev/null); got="$? $got"
  if [ "$got" = "$want" ]; then echo "ok $*"; else echo "BAD $*: got '$got', want '$want'"; bad=1; fi
}
c 1 '' grep x /dev/null
c 1 '' grep x
c 1 '' grep -q x
c 1 '/dev/null' grep -L x /dev/null
c 1 '' egrep x
c 0 '' sort /dev/null
c 0 '' date -f /dev/null
c 0 '' date -f -
c 1 'md5sum: /dev/null: no properly formatted checksum lines found' md5sum -c /dev/null
c 1 'sha256sum: -: no properly formatted checksum lines found' sha256sum -c
# a read that does fail is still told
c 2 'grep: .: Is a directory' grep x .
exit $bad

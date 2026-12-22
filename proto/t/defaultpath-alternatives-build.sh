#!/bin/sh
# SPDX-License-Identifier: MIT
# Build with DSH_DEFAULT_PATH='{env=APPU_FILES|exedir/..}/bin:/bin:/usr/bin'.
set -eu
D=$(realpath "${1:-build-release/dialectsh}")
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/slot/bin"
ln -s "$D" "$T/slot/bin/sh"
for value in unset empty set; do
  case $value in
    unset) set --; want=$T/slot/bin/../bin;;
    empty) set -- APPU_FILES=; want=$T/slot/bin/../bin;;
    set) set -- APPU_FILES=/s; want=/s/bin;;
  esac
  got=$(env -i LC_ALL=C DSH_NOFALLBACK=1 "$@" "$T/slot/bin/sh" -c 'echo "$PATH"')
  test "$got" = "$want:/bin:/usr/bin"
done
echo 'ok configured default path alternatives'

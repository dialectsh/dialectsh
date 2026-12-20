#!/bin/sh
# SPDX-License-Identifier: MIT
# Installer and copied-build checks; runs against either build kind.
set -eu
P=$(CDPATH= cd -- "${0%/*}/.." && pwd)
D=${1:-$P/build/dialectsh}
case $D in /*) ;; *) D=$PWD/$D;; esac
T=$(mktemp -d)
trap 'rm -rf "$T"' 0
trap 'exit 130' INT
trap 'exit 143' TERM
names=$("$D" --list-frontends)
[ -n "$names" ]
printf '%s\n' "$names" | sort -c
printf '%s\n' "$names" | grep -qx dialectsh-sh
printf '%s\n' "$names" | grep -qx dialectsh-jq
if [ -f "$P/lib/fe_python.lua" ]; then
  printf '%s\n' "$names" | grep -qx dialectsh-python
fi
DESTDIR="$T/stage space" PREFIX=/usr sh "$P/install.sh" "$D" > "$T/log"
bin="$T/stage space/usr/bin"
for name in $names; do
  [ "$(readlink "$bin/$name")" = dialectsh ]
  grep -F "made: $bin/$name -> dialectsh" "$T/log" > /dev/null
done
[ ! -e "$bin/sh" ]
echo 'ok installer uses reported frontend names and relative staged links'
mkdir -p "$T/conflict/usr/bin"
printf 'mine\n' > "$T/conflict/usr/bin/dialectsh-sh"
if DESTDIR="$T/conflict" PREFIX=/usr sh "$P/install.sh" "$D" > "$T/log" 2>&1; then exit 1; fi
[ ! -e "$T/conflict/usr/bin/dialectsh" ]
[ "$(cat "$T/conflict/usr/bin/dialectsh-sh")" = mine ]
echo 'ok installer refuses non-links before copying'
if DESTDIR="$T/stage space" PREFIX=/usr sh "$P/install.sh" "$D" > "$T/log" 2>&1; then exit 1; fi
echo 'ok installer refuses an existing binary'
mkdir -p "$T/foreign/usr/bin"
ln -s missing "$T/foreign/usr/bin/dialectsh-sh"
if DESTDIR="$T/foreign" PREFIX=/usr sh "$P/install.sh" "$D" > "$T/log" 2>&1; then exit 1; fi
[ ! -e "$T/foreign/usr/bin/dialectsh" ]
[ "$(readlink "$T/foreign/usr/bin/dialectsh-sh")" = missing ]
echo 'ok installer refuses foreign dangling links'

# The proposed C diagnostic is deliberately not implemented here; verify the loader contract.
if "$D" --help | grep -q 'inside the binary'; then
  env DSH_LIB="$T/missing" "$bin/dialectsh-sh" -c 'echo ok' | grep -qx ok
  echo 'ok copied release ignores DSH_LIB'
else
  status=0
  env -u DSH_LIB "$bin/dialectsh-sh" -c : > "$T/log" 2>&1 || status=$?
  [ "$status" = 2 ]
  grep -F runtime.lua "$T/log" > /dev/null
  DSH_LIB="$P/lib" "$bin/dialectsh-sh" -c 'echo ok' | grep -qx ok
  echo 'ok copied development build needs the source library'
fi
# Unknown future frontend names must not require an installer edit.
cat > "$T/reporter" <<'REPORT'
#!/bin/sh
printf '%s\n' dialectsh-future
REPORT
chmod +x "$T/reporter"
DESTDIR="$T/dynamic" PREFIX=/opt sh "$P/install.sh" "$T/reporter" > "$T/log"
[ "$(readlink "$T/dynamic/opt/bin/dialectsh-future")" = dialectsh ]
echo 'ok installer discovers names without a hard-coded list'

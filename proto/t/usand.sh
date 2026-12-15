#!/bin/sh
# SPDX-License-Identifier: MIT
# core/mod_usand.c (level-3 untrusted Lua) on its own: built with the vendored Lua, a stub runtime (t/usand/driver.lua) and a
# quarantine that poisons the untrusted state's freed memory (t/usand/stub.c). Each scenario runs in a process of its own and
# must print "ok NAME" and "host: clean exit": its error and out-of-memory paths may not crash, hang, or leave the trusted
# state's handler, C-call count or allocator changed. t/usand.sh [asan] (asan: AddressSanitizer instead of the quarantine;
# it needs the address space, so run it without ulimit -v). USAND_SRC=file tests another version of mod_usand.c.
# Each scenario runs twice: T capped by mod_usand.c's own count, then by the run account (core/acct.c, USAND_ACCT)
H=$(realpath "$(dirname "$0")/.."); LS=$H/../third_party/lua-5.4.9/src; CC=${CC:-cc}; O=$(mktemp -d); trap 'rm -rf "$O"' EXIT
CF="-O1 -g -w -DLUA_USE_POSIX -DLUAI_MAXCCALLS=4000 -I$LS"; Q="-Dfree=q_free -Drealloc=q_realloc"; X=
[ "$1" = asan ] && { CF="$CF -fsanitize=address -fno-omit-frame-pointer -DUSAND_ASAN"; X=-fsanitize=address; }
for f in "$LS"/l*.c; do case $f in */lua.c|*/luac.c) continue;; esac; b=${f##*/}; $CC $CF -c "$f" -o "$O/${b%.c}.o" & done; wait
$CC $CF $Q -I"$H/core" -c "${USAND_SRC:-$H/core/mod_usand.c}" -o "$O/mod_usand.o" && $CC $CF -I"$H/core" -c "$H/t/usand/stub.c" -o "$O/stub.o" && $CC $CF -I"$H/core" -c "$H/t/usand/main.c" -o "$O/main.o" &&
  $CC $CF -I"$H/core" -c "$H/core/acct.c" -o "$O/acct.o" &&
  $CC $X -o "$O/usand" "$O"/*.o -lm || { echo "BAD build"; exit 1; }
ulimit -c 0; bad=0; cd "$H/t/usand" || exit 1
for a in "" 16777216; do x=; [ -z "$a" ] || x=" (account)"
for s in hole1 hole2 ce ce-where ce_nogc ce_main hole4top_stale hole4top_nostale hole4nested sigcb handles oomsweep mm mm_cb idleak resoom tmem argnil argnum missing relfull reltop; do
  out=$(USAND_ACCT=$a timeout 30 "$O/usand" driver.lua $s 2>&1); st=$?
  case $out in *"ok $s"*"host: clean exit"*) [ $st = 0 ] && { echo "ok $s$x"; continue; };; esac
  echo "BAD $s$x (status $st): $(printf %s "$out" | grep -v '^\[\|^  \[' | tail -3 | tr '\n' ' ')"; bad=1
done; done
exit $bad

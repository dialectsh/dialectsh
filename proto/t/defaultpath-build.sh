#!/bin/sh
# SPDX-License-Identifier: MIT
# Build with DSH_SH=bash and
# DSH_DEFAULT_PATH='{env=APPU_FILES}/bin:{exedir}:{exedir}/..:/bin:/usr/bin'.
set -eu
D=$(realpath "${1:-build-release/dialectsh}")
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/slot" "$T/copied" "$T/app/bin"
ln -s "$D" "$T/slot/dialectsh-sh"
cp "$D" "$T/copied/dialectsh-sh"
for slot in "$T/slot" "$T/copied"; do
  ln -s dialectsh-sh "$slot/dialectsh"
  for value in unset empty set; do
    prefix=
    case $value in
      unset) set --;;
      empty) set -- APPU_FILES=;;
      set) set -- APPU_FILES="$T/app"; prefix=$T/app/bin:;;
    esac
    want=$prefix$slot:$slot/..:/bin:/usr/bin
    test "$(env -i LC_ALL=C DSH_NOFALLBACK=1 "$@" "$slot/dialectsh-sh" -c 'echo "$PATH"')" = "$want"
    test "$(env -i LC_ALL=C DSH_NOFALLBACK=1 "$@" "$slot/dialectsh-sh" -c 'command -v dialectsh-sh')" = "$slot/dialectsh-sh"
    test "$(env -i LC_ALL=C DSH_TEST_LUA=1 "$@" "$slot/dialectsh" --dialect lua -c '
      local S = R.newstate()
      R.shpath(S)
      local ip = R.need("noexec").interpreter(S, "script", {"script"}, "#!/usr/bin/env dialectsh-sh")
      print(ip)')" = "$slot/dialectsh-sh"
    test "$(env -i LC_ALL=C PATH= "$slot/dialectsh-sh" -c 'echo "${PATH-missing}"')" = ''
    # a bare argv[0], as a program's execve or a PATH lookup gives: the directory of the path execve was given
    if PY=$(command -v python3); then
      test "$(env -i LC_ALL=C "$@" "$PY" -I -c '
import os, sys
os.execve(sys.argv[1], ["sh", "-c", "echo $PATH"], dict(os.environ))' "$slot/dialectsh-sh")" = "$want"
    fi
  done
  env -i LC_ALL=C PATH="$slot" DSH_TEST_LUA=1 dialectsh --dialect lua -c '
    assert(R.need("defaultpath").expand("{exedir}") == os.getenv("PATH"))'
done
echo 'ok configured default path with copied slot and clean environments'

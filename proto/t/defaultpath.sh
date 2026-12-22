#!/bin/sh
# SPDX-License-Identifier: MIT
# Template expansion in an ordinary dev or release build.
set -eu
D=$(realpath "${1:-build/dsh}")
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/slot"
ln -s "$D" "$T/slot/dsh"
env -i LC_ALL=C DSH_NOFALLBACK=1 DSH_TEST_LUA=1 DXB_ROOT="$T" "$T/slot/dsh" --dialect lua -c '
  local expand = R.need("defaultpath").expand
  local root = os.getenv("DXB_ROOT")
  assert(expand("/bin:/usr/bin::.") == "/bin:/usr/bin::.")
  assert(expand("{exedir}:{exedir}/..") == root .. "/slot:" .. root .. "/slot/..")
  assert(expand("{env=DXB_ROOT}/bin:/bin") == root .. "/bin:/bin")
  assert(expand("{env=MISSING}/bin:/bin") == "/bin")
  assert(expand("{env=MISSING}") == "")
  assert(expand("{env=DXB_ROOT|exedir/..}/bin:/bin:/usr/bin") == root .. "/bin:/bin:/usr/bin")
  assert(expand("{env=MISSING|exedir/..}/bin") == root .. "/slot/../bin")
  assert(expand("{env=MISSING|env=ALSO_MISSING}/bin:/bin") == "/bin")
  assert(expand("{env=MISSING|env=DXB_ROOT|exedir}/bin") == root .. "/bin")
  assert(expand("{env=DXB_ROOT}/bin/{env=MISSING|exedir}") == root .. "/bin/" .. root .. "/slot")
  assert(expand("{unknown|exedir}") == "{unknown|exedir}")
  R.defaultpath = "{exedir}:/bin"
  local S = R.newstate()
  R.shpath(S)
  assert(R.which(S, "dsh") == root .. "/slot/dsh")
  local ip = R.need("noexec").interpreter(S, "script", {"script"}, "#!/usr/bin/env dsh")
  assert(ip == root .. "/slot/dsh")
'
env -i LC_ALL=C DSH_TEST_LUA=1 MISSING= "$T/slot/dsh" --dialect lua -c '
  assert(R.need("defaultpath").expand("{env=MISSING|exedir}/bin") ~= "/bin")
  assert(R.need("defaultpath").expand("/bin:{env=MISSING}/bin:/usr/bin") == "/bin:/usr/bin")'
(cd "$T" && env -i LC_ALL=C DSH_TEST_LUA=1 ./slot/dsh --dialect lua -c '
  assert(R.need("defaultpath").expand("{exedir}") == vp.getcwd() .. "/./slot")')
env -i LC_ALL=C DSH_TEST_LUA=1 DXB_LITERAL='{exedir}' "$T/slot/dsh" --dialect lua -c '
  assert(R.need("defaultpath").expand("{env=DXB_LITERAL}") == "{exedir}")'
# A bare argv[0] (env -i, a PATH lookup, a shell's exec): {exedir} is the directory of the path execve was given
# (AT_EXECFN), as in bash, not a PATH search that finds a decoy or nothing.
if PY=$(command -v python3); then
  mkdir "$T/decoy" "$T/copied"
  ln -s "$D" "$T/decoy/dsh"
  cp "$D" "$T/copied/dsh"
  ln -s ../slot/dsh "$T/decoy/link"
  # bare DIR PATHNAME [NAME=VALUE...]: run PATHNAME with argv[0] dsh from DIR, printing {exedir} and vp.execfn()
  LIB=$(dirname "$D")/../lib
  bare() {
    dir=$1 exe=$2
    shift 2
    (cd "$dir" && env -i LC_ALL=C DSH_TEST_LUA=1 DSH_LIB="$LIB" "$@" "$PY" -I -c '
import os, sys
os.execve(sys.argv[1], ["dsh", "--dialect", "lua", "-c",
  "print(R.need(\"defaultpath\").expand(\"{exedir}\")); print(vp.execfn())"], dict(os.environ))' "$exe")
  }
  test "$(bare / "$T/slot/dsh")" = "$T/slot
$T/slot/dsh"
  test "$(bare / "$T/slot/dsh" PATH="$T/decoy" | head -n 1)" = "$T/slot"
  test "$(bare / "$T/copied/dsh" | head -n 1)" = "$T/copied"
  test "$(bare / "$T/decoy/link" | head -n 1)" = "$T/decoy"
  test "$(bare "$T" ./slot/dsh | head -n 1)" = "$T/./slot"
  test "$(bare "$T" slot/dsh | head -n 1)" = "$T/slot"
  test "$(bare "$T/slot" dsh | head -n 1)" = "$T/slot/."
  # a bare name that the shell finds in PATH, then an exec without a path of its own
  test "$(cd / && env -i LC_ALL=C DSH_TEST_LUA=1 PATH="$T/slot" dsh --dialect lua -c '
    print(R.need("defaultpath").expand("{exedir}"))')" = "$T/slot"
  # a configured copy (shell-defaults beside the real binary, as build.sh writes it for a development build) and a
  # link to it: the PATH an empty environment gets, as in bash (t/defaultpath-build.sh checks a configured release)
  if test "$(env -i DSH_TEST_LUA=1 "$D" --dialect lua -c 'io.write(tostring(vp.libembedded()))')" = false; then
    mkdir -p "$T/conf/bin" "$T/link/bin"
    cp "$D" "$T/conf/bin/sh"
    printf 'sh\nx\n{exedir}:/bin:/usr/bin' >"$T/conf/bin/shell-defaults"
    ln -s ../../conf/bin/sh "$T/link/bin/sh"
    # path DIR PATHNAME: run PATHNAME with argv[0] sh from DIR in an empty environment, printing its PATH
    path() {
      (cd "$1" && env -i DSH_LIB="$LIB" "$PY" -I -c '
import os, sys
os.execve(sys.argv[1], ["sh", "-c", "echo $PATH"], {"DSH_LIB": os.environ["DSH_LIB"]})' "$2")
    }
    test "$(path / "$T/conf/bin/sh")" = "$T/conf/bin:/bin:/usr/bin"
    test "$(path / "$T/link/bin/sh")" = "$T/link/bin:/bin:/usr/bin"
    test "$(path "$T" link/bin/sh)" = "$T/link/bin:/bin:/usr/bin"
    # a script whose interpreter line names a bare sh (found from the directory): AT_EXECFN is the script, not the
    # shell, so the bare name is searched in /bin:/usr/bin as before
    printf '#!sh\necho "$PATH"\n' >"$T/script"
    chmod +x "$T/script"
    if test -x /bin/sh; then
      test "$(cd "$T/link/bin" && env -i DSH_LIB="$LIB" ../../script)" = /bin:/bin:/usr/bin
    fi
  fi
else
  echo 'skip bare argv[0] checks: no python3'
fi
echo 'ok default path templates'

#!/bin/sh
# SPDX-License-Identifier: MIT
# Build with DSH_SH=bash DSH_DEFAULT_PATH="$PWD/build:/usr/bin:/bin"
set -eu
B=$(realpath "${1:-build}")
path=$B:/usr/bin:/bin
for shell in "$B/dialectsh-sh" "$B/dialectsh-bash"; do
  test "$(env -i "$shell" -c 'echo "$PATH"; command -v dialectsh-python')" = "$path
$B/dialectsh-python"
  test "$(env -i PATH= "$shell" -c 'echo "${PATH-missing}"')" = ""
done
env -i "$B/dialectsh-sh" -c 'shopt -oq posix && [[ $BASH_VERSION ]]'
# Exercise the noexec interpreter resolver without needing a private mount.
env -i DSH_TEST_LUA=1 "$B/dialectsh" --dialect lua -c '
  local S = R.newstate()
  R.shpath(S)
  local ip = R.need("noexec").interpreter(S, "script", {"script"}, "#!/usr/bin/env dialectsh-python")
  assert(ip == R.defaultpath:match("^[^:]+") .. "/dialectsh-python")'
echo "ok shell defaults"

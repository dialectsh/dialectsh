# SPDX-License-Identifier: MIT
# Exercise shortest and longest removal, including overlapping separators.
set -eu
bash=${1:-build/bash}
for locale in C C.UTF-8; do
  out=$(LC_ALL=$locale "$bash" -c '
    for path in "α/β/file" "γ" "/dir/" "left//right"; do
      printf "%s|%s|%s|%s\n" "${path#*/}" "${path##*/}" "${path%/*}" "${path%%/*}"
    done
    v=abcababa
    printf "%s|%s|%s|%s\n" "${v#*aba}" "${v##*aba}" "${v%aba*}" "${v%%aba*}"
    v="a?b?c"
    printf "%s|%s\n" "${v#*\?}" "${v%\?*}"
    shopt -s extglob
    v=aaabc
    printf "%s|%s\n" "${v##*(a)}" "${v%+(c)}"
  ')
  [ "$out" = 'β/file|file|α/β|α
γ|γ|γ|γ
dir/||/dir|
/right|right|left/|left
ba||abcab|abc
b?c|a?b
bc|aaab' ] || { printf 'BAD %s\n%s\n' "$locale" "$out"; exit 1; }
  echo "ok trim $locale"
done

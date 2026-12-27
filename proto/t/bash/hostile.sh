#!/bin/sh
# SPDX-License-Identifier: MIT
# hostile.sh BASH: what is stricter here than in bash (the table that both share: cases/assoc-keys-hostile.sh). A key or
# an operand from data, k and v below, in (( )), $(( )), $[ ], [[ -eq ]], a slice or the subscript of a word runs no
# command and writes no element but those that the expression names, also where a key is in an indexed array's subscript,
# v[m[$k]] or v["m[$k]"]. Not so, as in bash, where the text of a subscript is read again after its expansion: a name
# given to a builtin (let, declare, read, printf -v, unset, test -v), [[ -v ]], a subscript in w=([...]=...), and an
# expression or a name that a variable holds. There k='x],m[z]=9,m[y' in w[m[$k]] ends its subscript and writes m[z].
# usage: t/bash/hostile.sh [build/bash]
cd "$(dirname "$0")" || exit 2
bash=${1:-$PWD/../../build/bash}
tmp=${TMPDIR:-/tmp}/dshhostile.$$
mkdir "$tmp" || exit 2
trap 'rm -f "$tmp/RAN" "$tmp/table.sh" "$tmp/out"; rmdir "$tmp"' EXIT
cat > "$tmp/table.sh" <<'E'
keys=('a[$(: >RAN)],0]+k,y' '$(: >RAN)' '`: >RAN`' 'x]=7,y' 'x],m[z' 'a,b' ',' ']' '[' '][' 'x=7' 'x];m[z]=9;' '1?2:3'
  'x]?m[z]=9:m[y' ':' "it's" 'a"b' '\' 'a\]b' 'x]++' 'a b' 'x],m[z]=9,m[y' "x'y'")
operands=('' UNSET 1 '1 +' ')' 'a[$(: >RAN)],0]+k,y' 'x]=7,y' '$(: >RAN)' 'm[$(: >RAN)]')
templates=('(( w[m[$k]]=$v ))' '(( w[m[$k]$v]=1 ))' 'echo $(( w[m[$k]$v] ))' 'w[m[$k]+$v]=8' 'echo ${w[m[$k]$v]}'
  '(( w[m[$k] + m[$v]]=4 ))' 'w[m[$k]]=$v' '[[ w[m[$k]]+$v -eq 1 ]]' 'echo ${s:w[m[$k]]$v:1}' 'echo $(( w[w[m[$k]]] + $v ))'
  '(( m[$k] += $v ))' '(( m[$k]$v ))' '(( $v m[$k] ))' 'echo $(( m[$k] ? $v : 5 ))' 'echo $(( 1 ? m[$k] : $v ))'
  'for (( m[$k]=$v; n++<1; m[$k]+=$v )); do :; done' 'echo ${s:m[$k]$v:1}' '[[ m[$k]+$v -eq 1 ]]' 'echo $[ m[$k] + $v ]'
  '(( m[$k]+++$v ))' '(( m[$k]=1, m[$v]=2 ))' '(( w["m[$k]"]=$v ))' '(( w["m["$k"]$v"]=1 ))' '(( w[m"[$k]+"$v]=1 ))'
  'echo $(( w["m[$k]"$v] ))' '(( w[w["m[$k]"]]=$v ))' '(( w["m[$k]+m[$v]"]=4 ))' 'w["m[$k]"$v]=8' 'echo ${w["m[$k]$v"]}'
  '[[ w["m[$k]"]$v -eq 1 ]]' 'for (( w["m[$k]"]=$v; n++<1; w["m["$k"]"]+=1 )); do :; done' 'echo ${s:w["m[$k]"]:1}'
  '(( m["$k]"=$v ))' '(( m[$k"]"$v ))' 'echo $(( m["$k]" + m["$v]" ))' '(( "m[$k]"=$v ))')
s=abcdef count=0
for t in "${templates[@]}"; do
  for k in "${keys[@]}"; do
    for v in "${operands[@]}"; do
      (
        [[ $v == UNSET ]] && unset v
        declare -A m=([q]=3)
        w=(1 2 3)
        trap 'for e in "${!m[@]}"; do [[ $e == q || $e == "$k" || $e == "$v" ]] || echo "WROTE $e: $t|$k|$v"; done' EXIT
        eval "$t"
      ) 2> /dev/null | grep '^WROTE'
      [[ -e RAN ]] && { echo "RAN $t|$k|$v"; rm RAN; }
      (( count++ ))
    done
  done
done
echo "combinations $count"
E
# (what an endless loop would write or hold is limited)
( cd "$tmp" && ulimit -v "${VLIMIT:-4000000}" && ulimit -f 20000 && timeout "${CHECK_TIMEOUT:-900}" "$bash" table.sh ) > "$tmp/out" 2>&1
if [ "$(cat "$tmp/out")" = "combinations 7452" ]; then
  echo "ok bash hostile keys: 7452 combinations"
else
  head -n 20 "$tmp/out"
  echo "FAIL bash hostile keys"
  exit 1
fi

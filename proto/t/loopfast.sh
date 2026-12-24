#!/bin/sh
# SPDX-License-Identifier: MIT
# The fast paths of shell loops keep their meaning: the loop runners (lib/rt/loops.lua), the sh command path's short
# cut for builtins and functions (lib/rt/shfast.lua) and the quick forms of test and [. Each case is one -c script,
# its output (newlines as ~, the binary's path or the name bash as SH) and status as dash or bash give them, except where a note says
# otherwise. No case writes a file. usage: t/loopfast.sh [dsh]
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}"); bad=0
# c DIALECT NAME WANT SCRIPT
c() {
  got=$(timeout 10 "$D" --dialect "$1" -c "$4" 2>&1); st=$?
  got=$(printf '%s' "$got" | sed "s#$D#SH#g; s#bash: line #SH: line #g" | tr '\n' '~')/$st
  if [ "$got" = "$3" ]; then echo "ok $1-$2"; else echo "BAD $1-$2: want '$3' got '$got'"; bad=1; fi
}
c sh while-status '3 1/0' 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); false; done; echo $i $?'
c sh until-status '2 0/0' 'i=0; until [ $i -ge 2 ]; do i=$((i+1)); done; echo $i $?'
c sh never-ran '0/0' 'false; while false; do :; done; echo $?'
c sh break-in-cond '0/0' 'false; while break; do :; done; echo $?'
c sh continue-in-cond '4/0' 'i=0; while i=$((i+1)); [ $i -lt 4 ] || break; continue; do echo no; done; echo $i'
c sh break-status '0/0' 'while :; do false; break; done; echo $?'
c sh nest-levels '1x~2x~end 0/0' 'for a in 1 2 3; do for b in x y z; do [ $b = y ] && continue 2; [ $a = 3 ] && break 2; echo $a$b; done; done; echo end $?'
c sh while-nest-levels \
  '11~21~3 1/0' \
  'i=0; while :; do i=$((i+1)); j=0; while :; do j=$((j+1)); [ $j = 2 ] && continue 2; [ $i = 3 ] && break 2; echo $i$j; done; done; echo $i $j'
c sh return-in-loop '7/0' 'f() { for x in a b; do while :; do return 7; done; done; }; f; echo $?'
c sh return-in-cond '4~still/0' 'f() { while return 4; do :; done; echo no; }; f; echo $?; set -e; false || echo still'
c sh errexit-body '1/0' '(set -e; i=0; while :; do i=$((i+1)); [ $i -lt 3 ]; done; echo no); echo $?'
c sh errexit-cond 'ok/0' '(set -e; while false; do :; done; until true; do :; done; echo ok)'
c sh errexit-after-cond-return 'caught~1/0' '(set -e; f() { while return 1; do :; done; }; f || echo caught; false; echo no); echo $?'
c sh for-empty '0/0' 'false; for x in; do :; done; echo $?'
c sh for-status '1/0' 'for x in a b; do false; done; echo $?'
c sh for-var 'c/0' 'for x in a b c; do :; done; echo $x'
c sh for-redirect 'a~b/0' 'for x in a b; do echo $x >&2; done 2>&1'
c sh while-redirect '1~2/0' 'i=0; while [ $i -lt 2 ]; do i=$((i+1)); echo $i >&2; done 2>&1 >/dev/null'
c sh while-read '[a]~[b]/0' 'printf '\''a\nb\n'\'' | while read l; do echo [$l]; done'
# (dash has no ERR trap)
c sh err-trap 'ERR~1/0' 'trap '\''echo ERR'\'' ERR; while false; do :; done; i=0; while [ $i -lt 1 ]; do i=1; false; done; echo $?'
# (dash refuses [ as a function name)
c sh shadow-bracket 'fn 0 -lt 2 ]~fn 1 -lt 2 ]~fn 2 -lt 2 ]/0' '[ () { echo fn "$@"; }; i=0; while [ $i -lt 2 ]; do i=$((i+1)); done 2>&1 | head -3'
c sh shadow-true 'mytrue~0/0' 'true() { echo mytrue; return 1; }; while true; do echo body; done; echo $?'
c sh shadow-echo 'E:1~E:2/0' 'echo() { printf '\''E:%s\n'\'' "$*"; }; for x in 1 2; do echo $x; done'
c sh xtrace-toggle '+ : 2~+ set +x/0' 'for x in 1 2; do [ $x = 2 ] && set -x; : $x; done 2>&1; set +x'
c sh test-numbers \
  '000101/0' \
  'for p in '\''3 -lt 10'\'' '\''-3 -gt -10'\'' '\''007 -eq 7'\'' '\''1 -ne 1'\'' '\''5 -ge 5'\'' '\''4 -le 3'\''; do [ $p ]; printf %s $?; done; echo'
# (dash names the command [)
c sh test-bad-number \
  'SH: 1: test: Illegal number: x~2~SH: 1: test: Illegal number: 99999999999999999999~2/0' \
  '[ x -lt 3 ]; echo $?; [ 99999999999999999999 -gt 1 ]; echo $?'
c sh test-forms '111001/0' '[ ]; printf %s $?; [ "" ]; printf %s $?; [ -n "" ]; printf %s $?; [ -z ]; printf %s $?; [ a = a ]; printf %s $?; [ ! x ]; echo $?'
c sh func-loop '2/0' 'f() { r=$1; }; i=0; while [ $i -lt 3 ]; do f $i; i=$((i+1)); done; echo $r'
c sh special-colon '0/0' ': > /dev/null; set -- a b; while [ $# -gt 0 ]; do shift; done; echo $#'
c sh write-error '1/0' 'for x in 1; do echo x > /dev/full; done 2>/dev/null; echo $?'
c sh signal-trap-in-loop 'got/3' 'trap '\''echo got; exit 3'\'' USR1; i=0; while :; do i=$((i+1)); [ $i = 5 ] && kill -USR1 $$; done'
c bash while-status '3 1/0' 'i=0; while (( i < 3 )); do ((i++)); false; done; echo $i $?'
c bash break-in-cond '0/0' 'false; while false; break; do :; done; echo $?'
c bash until-break-in-cond '0/0' 'until false; break; do :; done; echo $?'
c bash pipestatus '0 1/0' 'while true | false; do :; done; echo ${PIPESTATUS[@]}'
c bash never-ran '0 1/0' 'while false; do :; done; echo $? ${PIPESTATUS[@]}'
c bash fn-break \
  'SH: line 1: break: only meaningful in a `for'\'', `while'\'', or `until'\'' loop~no~SH: line 1: break: only meaningful in a `for'\'', `while'\'', or `until'\'' loop~no~0/0' \
  'h() { break; }; for x in 1 2; do h; echo no; done; echo $?'
c bash nest-levels \
  '1x~2x~end 0/0' \
  'for a in 1 2 3; do for b in x y z; do [[ $b = y ]] && continue 2; [[ $a = 3 ]] && break 2; echo $a$b; done; done; echo end $?'
c bash afor '0~2~3/0' 'for ((i=0;i<5;i++)); do (( i == 1 )) && continue; (( i == 3 )) && break; echo $i; done; echo $i'
c bash errexit 'in~ok/0' '(set -e; f() { false; echo in; }; while f; do break; done; echo ok)'
c bash err-trap 'ERR1/0' 'trap '\''echo ERR$?'\'' ERR; while false; do :; done; false; trap - ERR'
c bash test-forms \
  '10000SH: line 1: [: x: integer expected~2/0' \
  '[ ]; printf %s $?; [ -z ]; printf %s $?; [ a == a ]; printf %s $?; [ 007 -eq 7 ]; printf %s $?; test 1 -ne 2; printf %s $?; [ x -lt 1 ]; echo $?'
c bash shadow-bracket 'fn~1/0' '[() { echo fn; }; [ 1 -lt 2 ]; enable -n test; test 2>/dev/null; echo $?'
c bash for-var 'c/0' 'for x in a b c; do :; done; echo $x'
c bash for-redirect 'a~b/0' 'for x in a b; do echo $x >&2; done 2>&1'
c bash debug-trap 'D:for x in 1~D:f~D:trap - DEBUG/0' 'f() { :; }; trap '\''echo D:$BASH_COMMAND'\'' DEBUG; for x in 1; do f; done; trap - DEBUG'
# for over a brace range: as many words as a 64-bit number can hold (bash has no memory for them; here each is made when
# its turn comes), and the smallest number as a bound. These gave no word, and one float
for s in bash zsh; do
  c $s brace-range-largest '2~9223372036854775807~x0/0' 'for i in {0..9223372036854775807}; do [ "$i" = 2 ] && break; done
    echo "$i"; for i in {9223372036854775807..0}; do break; done; echo "$i"
    for i in x{0..9223372036854775807..1}; do break; done; echo "$i"'
  c $s brace-range-smallest '-9223372036854775807~-9223372036854775790 19~x-9223372036854775808/0' 'n=0
    for i in {-9223372036854775808..-9223372036854775790}; do n=$((n+1)); [ "$n" = 2 ] && echo "$i"; done; echo "$i $n"
    for i in x{-9223372036854775770..-9223372036854775808..2}; do :; done; echo "$i"'
done
exit $bad

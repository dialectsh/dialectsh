#!/bin/sh
# SPDX-License-Identifier: MIT
# Parameter expansions, case patterns and quoted fragments keep their meaning where the code generators make their
# constant parts once (the table K, lib/fe_sh.lua and lib/fe_bash.lua) and where R.pwstr and R.bx.pestr take
# ${x op word} without the fragment lists. Each case is one -c script, its output (newlines as ~, the binary's path
# or the name bash as SH) and status as dash (sh cases) or GNU bash (bash cases) give them. No case writes a file.
# usage: t/expandfast.sh [dsh]
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}"); bad=0
# c DIALECT NAME WANT SCRIPT
c() {
  got=$(timeout 10 "$D" --dialect "$1" -c "$4" 2>&1); st=$?
  got=$(printf '%s' "$got" | sed "s#$D#SH#g; s#bash: line #SH: line #g" | tr '\n' '~')/$st
  if [ "$got" = "$3" ]; then echo "ok $1-$2"; else echo "BAD $1-$2: want '$3' got '$got'"; bad=1; fi
}
c sh trim-ops 'def/ghi ghi abc/def abc/0' 'x=abc/def/ghi; echo ${x#*/} ${x##*/} ${x%/*} ${x%%/*}'
# (random-once: bash reads RANDOM twice for ${RANDOM#p} and ${RANDOM//p/r}, dialectsh once: only the operators where they agree)
c sh trim-ops-again 'def/ghi ghi abc/def abc/0' 'x=abc/def/ghi; echo ${x#*/} ${x##*/} ${x%/*} ${x%%/*}'
c sh trim-nomatch 'abc abc abc abc/0' 'x=abc; echo ${x#*/} ${x%/*} ${x#z} ${x%z}'
c sh trim-empty '[][][]/0' 'x=; echo "[${x#*/}][${u%/*}][${x##a}]"'
c sh trim-quoted-star 'a* a* *a *a*  []/0' 'x='\''*a*'\''; echo "${x#"*"}" ${x#\*} "${x%'\''*'\''}" "${x#*}" "${x##*}" "[${x%%*}]"'
c sh trim-class 'anana anana bana a/0' 'x=banana; echo ${x#[ab]} ${x#?} ${x%[!a]*} ${x##*[n]}'
c sh trim-var-pattern 'foo.tar foo.tar foo.tar foo/0' 'x=foo.tar.gz p=.gz; echo ${x%$p} ${x%"$p"} ${x%.*} ${x%%.*}'
c sh trim-loop 'b2c3 a~c3 a1b~a1b2c/0' 'x=a1b2c3; for i in 1 2 3; do echo ${x#*$i} ${x%$i*}; done'
c sh trim-loop-const 'ed0ed1ed2ed3ed4/0' 'i=0; s=; while [ $i -lt 5 ]; do x=d$i/e; s=$s${x#*/}${x%/*}; i=$((i+1)); done; echo $s'
c sh trim-split \
  '[c]~[d]~<q>~<r>/0' \
  'x='\''a b/c d'\''; for w in ${x#*/}; do echo "[$w]"; done; IFS=/; y=p/q/r; for w in ${y#p/}; do echo "<$w>"; done'
c sh trim-glob '/nonexistent-zz*~/nonexistent-zz*/0' 'x=a/nonexistent-zz*; echo ${x#a}; set -f; echo ${x#a}'
c bash trim-positional '1 1 2 3 a b c~[a]~[b]~[c]/0' 'set -- a/1 b/2 c/3; echo ${1#*/} "${@#*/}" ${*%/*}; for w in "${@%/*}"; do echo "[$w]"; done'
c sh trim-func 'c~d.e~plain/0' 'f() { r=${1##*/}; r=${r%.*}; echo $r; }; f /a/b/c.txt; f d.e.f; f plain'
c sh trim-strand 'b def~d def~f def~h def/0' 'f() { echo "${1#*/}" "${u:-def}"; }; (f a/b); f c/d & wait; echo $(f e/f); v=`f g/h`; echo "$v"'
c sh trim-eval-trap 'v~k/0' 'x=k/v; eval '\''echo ${x#*/}'\''; trap '\''echo ${x%/*}'\'' EXIT; :'
c sh set-u-trim 'x~failed 2/0' 'set -u; x=a; echo ${x#a}x; (echo ${nope#a}) 2>/dev/null || echo failed $?'
c sh len '5 0 0~3/0' 'x=hello; e=; echo ${#x} ${#e} ${#u}; set -- a b c; echo ${#}'
c sh defaults '[def][d2][][set][][s3][]/0' 'x=hi e=; echo "[${u:-def}][${e:-d2}][${e-d3}][${x:+set}][${e:+s2}][${e+s3}][${u+s4}]"'
c sh defaults-quoted \
  '[]~[a b]~[a]~[b c]~[a]~[b c]/0' \
  'set -- a '\''b c'\''; x=hi; for w in "${u:-}" "${u-"a b"}" "${x:+"$@"}" ${u:-"$@"}; do echo "[$w]"; done'
c sh defaults-assign 'def  home/0' 'y=${u:-def} z=${x:+alt} w=${e-$HOME}; echo "$y $z" ${w:+home}'
c sh default-tilde 'same2~~/0' '[ "${u:-~}" = "$HOME" ] && echo same; v=${u:-~/x}; [ "$v" = "$HOME/x" ] && echo same2; echo "${u:-~}"'
c sh default-assign-op 'first first~first first~ []/0' 'echo ${u:=first} $u; echo ${u:=second} $u; echo "${v=}" "[$v]"'
c sh default-error 'custom message~st 2/0' '(echo ${u?custom message}) 2>&1 | sed '\''s/^.*: //'\''; (: ${u:?}) 2>/dev/null || echo st $?'
c sh default-split '[p]~[q]~[p q]/0' 'x='\''p q'\''; for w in ${u:-$x} ${u:-"$x"}; do echo "[$w]"; done'
c sh default-loop 'd0~d1x~d2x/0' 'i=0; while [ $i -lt 3 ]; do v=${u:-d$i}${x:+x}; echo $v; x=1; i=$((i+1)); done'
c sh case-loop \
  'CH~CH~Q~A~other~STAR~EMPTY/0' \
  'for x in foo.c bar.h '\''q r1'\'' a1 zz '\''*'\'' '\'''\''; do case $x in a*) echo A;; *.c|*.h) echo CH;; "q r"*) echo Q;; '\''*'\'') '\
'echo STAR;; '\'''\'') echo EMPTY;; *) echo other;; esac; done'
c sh case-class 'ab-a~ab-b~no-1~no-_~no--/0' 'for x in a b 1 _ -; do case $x in [!a-z]) echo no-$x;; [ab]) echo ab-$x;; ?) echo any-$x;; esac; done'
c sh case-var 'pat~lit~none/0' 'p='\''a*'\''; for x in abc '\''a*'\'' b; do case $x in "$p") echo lit;; $p) echo pat;; *) echo none;; esac; done'
c sh case-backslash 'bs~has~st/0' 'for x in '\''\'\'' '\''a\b'\'' '\''*'\''; do case $x in \\) echo bs;; *\\*) echo has;; \*) echo st;; esac; done'
c sh case-status '0~0/0' 'case x in y) ;; esac; echo $?; false; case x in x) ;; esac; echo $?'
c sh quoted-frags '3|pre-hi-post|a b|hilithi/0' 'x=hi; set -- "pre-${x}-post" "a b" "${x}"'\''lit'\''"$x"; echo "$#|$1|$2|$3"'
c sh quoted-loop '<0>|x y|<1>|x y|<2>|x y|/0' 'i=0; while [ $i -lt 3 ]; do set -- "<$i>" "x y"; printf '\''%s|'\'' "$@"; i=$((i+1)); done; echo'
c sh ifs-literal '4/0' 'IFS=:; x=a:b; set -- $x "c:d" c:d; echo $#; unset IFS'
c bash replace 'bonono bonana Banana bananA banana ba baana/0' 'x=banana; echo ${x//a/o} ${x/a/o} ${x/#b/B} ${x/%a/A} ${x/#a/X} ${x//an} "${x/n/}"'
c bash replace-amp 'a[b]c a&c <a>b<c>~a[&]c/0' 'x=abc; echo "${x/b/[&]}" "${x/b/\&}" "${x//[ac]/<&>}"; shopt -u patsub_replacement; echo "${x/b/[&]}"'
c bash replace-pattern 'aSb?c a*bQc a_b_c Zb?c/0' 'x='\''a*b?c'\''; echo "${x//\*/S}" "${x//"?"/Q}" ${x//[*?]/_} "${x/#a\*/Z}"'
c bash replace-loop 'aN-bN a0_b0~aN-bN a1_b1~aN-bN a2_b2/0' 'i=0; while (( i < 3 )); do x=a$i-b$i; echo ${x//$i/N} ${x/-/_}; ((i++)); done'
c bash slice 'bcd gh cdefgh abcdefg fg [] x/0' 'x=abcdefgh; echo ${x:1:3} ${x: -2} ${x:2} ${x:0:-1} ${x: -3:2} "[${x:10}]" ${x:1:0}x'
c bash slice-arith 'cde cdefgh fgh/0' 'x=abcdefgh n=2; echo ${x:n:n+1} ${x:$n} ${x: n-5}'
c bash case-mod \
  'HELLO WORLD hello world Hello World hello World heLLO WOrLd HELLO wORLD/0' \
  'x='\''hello World'\''; echo ${x^^} ${x,,} ${x^} ${x,} ${x^^[lo]} ${x~~}'
c bash arrays-trim \
  'a b c x y z w b 3 5~3 c/0' \
  'a=(x/a y/b '\''z w/c'\''); echo ${a[@]#*/} "${a[@]%/*}" ${a[1]#*/} ${#a[@]} ${#a[2]}; b=("${a[@]#*/}"); echo ${#b[@]'\
'} "${b[2]}"'
c bash arrays-replace 'oo bo co Xa Xa Xa~w/0' 'a=(aa ba ca); echo "${a[@]//a/o}" ${a[*]/#?/X}; declare -A h=([k]=v/w); echo ${h[k]#*/}'
c bash arrays-default '[empty] [e0]~set 1 2/0' 'a=(); echo "[${a[@]:-empty}]" "[${a[0]:-e0}]"; a=(1 2); echo ${a[@]:+set} "${a[@]:-no}"'
c bash extglob \
  'abc456 123abc 123_b_456 123abc456~num~abc456/0' \
  'shopt -s extglob; eval '\''x=123abc456; echo ${x##+([0-9])} ${x%%+([0-9])} ${x//@(a|c)/_} "${x#!(1)}"; case $x in'\
' +([0-9])*) echo num;; esac; y=${x##*([0-9])}; echo $y'\'''
c bash nocasematch \
  'ci~m~HeLLo He__o/0' \
  'shopt -s nocasematch; x=HeLLo; case $x in hello) echo ci;; *) echo cs;; esac; [[ $x == h* ]] && echo m; echo $'\
'{x#h} ${x//l/_}'
c bash locale-utf8 '4 /üx é/ü /ü É/ÜX é/ux/0' 'export LC_ALL=C.UTF-8; v=é/üx; echo ${#v} ${v#?} ${v%?} ${v:1:2} ${v^^} ${v//ü/u}'
c bash locale-c '6 é é/üX/0' 'export LC_ALL=C; v=é/üx; echo ${#v} ${v:0:2} ${v^^}'
c bash set-u \
  'x 1 a~nope: unbound variable~ok []/0' \
  'set -u; x=a; echo ${x#a}x ${#x} ${x:-d}; (echo ${nope#a}) 2>&1 | sed '\''s/^.*: line [0-9]*: //'\''; echo ${nope:-ok'\
'} "[${nope:+no}]"'
c bash nameref \
  'ue 6 val/ue VAL/UE val/Ue~1/0' \
  'x=val/ue; declare -n r=x; echo ${r#*/} ${#r} ${r:-d} ${r^^} ${r//u/U}; a=(p/1 q/2); declare -n ra=a; echo "${r'\
'a#*/}"'
c bash indirect 'b a/b 1/0' 'x=a/b; n=x; echo ${!n#*/} ${!n:-d} ${#n}'
c bash special \
  '2 b c d3 2 2 1/2 b c 0~one/0' \
  'set -- 1/2 '\''b c'\''; echo ${1#*/} ${2:-d} ${3:-d3} ${#@} ${#*} "${@:-none}" ${?:-q}; false; echo ${?/1/one}'
c bash random-once 'once x/0' 'RANDOM=7; a=${RANDOM:+x}; d=${RANDOM:-z}; e=$RANDOM; RANDOM=7; : $RANDOM $RANDOM; [ $e = $RANDOM ] && echo once $a'
c bash defaults \
  '[def][d2][][set][]~[a b c][a b c]/0' \
  'x=hi e=; set -- a '\''b c'\''; y=${u:-def}; z=${e:-d2} w=${e-d3} v=${x:+set} t=${e:+s2}; echo "[$y][$z][$w][$v][$t]"'\
'; q=${u:-"$@"}; p=${u:-$*}; echo "[$q][$p]"'
c bash defaults-quoted \
  '<><x><a b><a><b c><a><b c>/0' \
  'set -- a '\''b c'\''; x=hi; printf '\''<%s>'\'' "${u:-}" "${x:+x}" "${u-"a b"}" "${x:+"$@"}" ${u:-"$@"}; echo'
c bash defaults-ifs '[a:b c]~<a>~<b c>/0' 'set -- a '\''b c'\''; IFS=:; k=${u:-$*}; echo "[$k]"; for w in ${u:-$*}; do echo "<$w>"; done'
c bash default-tilde 'same2~~/0' '[ "${u:-~}" = "$HOME" ] && echo same; v=${u:-~/x}; [ "$v" = "$HOME/x" ] && echo same2; echo "${u:-~}"'
c bash trim-func \
  'b arg none~d.e arg none~plain arg none/0' \
  'f() { local r=${1##*/}; r=${r%.*}; echo $r ${1:+arg} "${2:-none}"; }; for p in /a/b.c d.e.f plain; do f $p; do'\
'ne'
c bash trim-strand \
  'b def a-b~d def c-d~f def e-f~h def g-h/0' \
  'f() { echo "${1#*/}" "${u:-def}" "${1//\//-}"; }; (f a/b); f c/d & wait; echo $(f e/f); f g/h | cat'
c bash case-loop \
  'CH~CH~Q~A~other~STAR~EMPTY/0' \
  'for x in foo.c bar.h '\''q r1'\'' a1 zz '\''*'\'' '\'''\''; do case $x in a*) echo A;; *.c|*.h) echo CH;; "q r"*) echo Q;; '\''*'\'') '\
'echo STAR;; '\'''\'') echo EMPTY;; *) echo other;; esac; done'
c bash case-fall 'A~B~any~B~any/0' 'for x in a b; do case $x in a) echo A;& b) echo B;;& *) echo any;; esac; done'
c bash cond-pattern \
  '1~3~1~2~3/1' \
  'for x in abc '\''a*c'\'' xyz; do [[ $x == a* ]] && echo 1; [[ $x == "a*"c ]] && echo 2; [[ $x != *z ]] && echo 3; do'\
'ne'
c bash quoted-frags \
  '5|pre-hi-post|a b|hilithi|i|Hi/0' \
  'x=hi; set -- "pre-${x}-post" "a b" "${x}"'\''lit'\''"$x" "${x#h}" "${x/h/H}"; echo "$#|$1|$2|$3|$4|$5"'
c bash trim-glob '/nonexistent-zz*~[/nonexistent-zz*]/0' 'x=a/nonexistent-zz*; echo ${x#a}; shopt -s nullglob; echo "[${x#a}]" [${x#a}]'
c bash xtrace '+ x=a/b~+ y=b~+ echo a~a~+ set +x/0' 'set -x; x=a/b; y=${x#*/}; echo "${x%/*}"; set +x'
c sh concat-words \
  '[pre-hi-post]~[a]~[b cz]~[qa]~[b c]~[ahi*nonexistent-zz]~[*hi]~[hi*]~[~hi]~[2hi]~[shi]/0' \
  'set -- a '\''b c'\''; x=hi; for w in "pre-${x}-post" "${u:-"$@"}z" "q${x:+"$@"}" "a$x"*nonexistent-zz "*$x" "$x"'\''*'\'' '\
'"~$x" "${#x}$x" "$(echo s)$x"; do echo "[$w]"; done'
c sh concat-assign '[prehia b c~hi*]~[a:b c-hi]/0' 'set -- a '\''b c'\''; x=hi; y=pre$x${u:-"$@"}~$x"*"; echo "[$y]"; IFS=:; z=$*-$x; echo "[$z]"'
c bash concat-words \
  '[pre-hi-post]~[a]~[b cz]~[qa]~[b c]~[ahi*nonexistent-zz]~[*hi]~[hi*]~[~hi]~[2hi]/0' \
  'set -- a '\''b c'\''; x=hi; for w in "pre-${x}-post" "${u:-"$@"}z" "q${x:+"$@"}" "a$x"*nonexistent-zz "*$x" "$x"'\''*'\'' '\
'"~$x" "${#x}$x"; do echo "[$w]"; done'
c bash concat-nameref '7 x1|2|3~p1 2 3/0' 'a=(1 2 3); declare -n r='\''a[@]'\''; set -- "x$r" "$r" "y${r}z"; echo $# "$1|$2|$6"; v="p$r"; echo "$v"'
c bash concat-unset 'a1~nope: unbound variable/0' 'set -u; x=1; echo "a$x"; (echo "a$nope") 2>&1 | sed '\''s/^.*: line [0-9]*: //'\'''
exit $bad

#!/bin/sh
# SPDX-License-Identifier: MIT
# The bash frontend's fast paths keep bash's meaning: the simple command short cut (lib/rt/bash_simple.lua) with $_,
# PIPESTATUS, ERR and DEBUG traps (set -E, set -T, declare -t, traps set or cleared on the way), set -e, signals and
# write errors; arithmetic commands and for (( )) headers written without expansions. Each case is one -c script, its
# output (newlines as ~, the binary's path or the name bash as SH) and status as GNU bash 5.3 gives them. No case
# writes a file. usage: t/bashfast.sh [dsh]
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}"); bad=0
# c DIALECT NAME WANT SCRIPT
c() {
  got=$(timeout 10 "$D" --dialect "$1" -c "$4" 2>&1); st=$?
  got=$(printf '%s' "$got" | sed "s#$D#SH#g; s#bash: line #SH: line #g" | tr '\n' '~')/$st
  if [ "$got" = "$3" ]; then echo "ok $1-$2"; else echo "BAD $1-$2: want '$3' got '$got'"; bad=1; fi
}
c bash lastarg-builtin 'b~y~q/0' \
  'true a b; echo $_; f() { :; }; f x y; echo $_; false q; echo $_'
c bash lastarg-err-trap 'T:q~T:q~T:s~T:s/0' \
  'trap '\''echo T:$_'\'' ERR; false p q; echo $_; f() { return 3; }; f r s; echo $_'
c bash lastarg-break '1~2/0' \
  'for x in 1; do break 1; done; echo $_; for y in a; do for z in b; do continue 2; done; done; echo $_'
c bash pipestatus-builtin '0~1~1 0~0 1/0' \
  'true; echo ${PIPESTATUS[@]}; false; echo ${PIPESTATUS[@]}; ! true; echo $? ${PIPESTATUS[@]}; ! false; echo $? '\
'${PIPESTATUS[@]}'
c bash pipestatus-fn '0~4/0' \
  'f() { true | false | true; }; f; echo ${PIPESTATUS[@]}; g() { return 4; }; g; echo ${PIPESTATUS[@]}'
c bash err-trap-builtin 'ERR1 false~ERR1 [ 1 = 2 ]~ERR1 test -z x~end/0' \
  'trap '\''echo ERR$? $BASH_COMMAND'\'' ERR; false; [ 1 = 2 ]; : ; test -z x; echo end'
c bash err-trap-fn-noE 'in~ERR2~after 2/0' \
  'trap '\''echo ERR$?'\'' ERR; f() { false; echo in; return 2; }; f; echo after $?'
c bash err-trap-fn-E 'ERR1 f~in~ERR2~after 2/0' \
  'set -E; trap '\''echo ERR$? ${FUNCNAME[0]}'\'' ERR; f() { false; echo in; return 2; }; f; echo after $?'
c bash err-trap-set-in-fn 'FERR1~FERR1~end/0' \
  'f() { trap '\''echo FERR$?'\'' ERR; false; }; f; false; trap - ERR; false; echo end'
c bash err-trap-cleared-mid 'E1~E1~end/0' \
  'trap '\''echo E$?'\'' ERR; for i in 1 2 3; do false; [ $i = 2 ] && trap - ERR; done; echo end'
c bash err-trap-cond 'end/0' \
  'trap '\''echo E$?'\'' ERR; if false; then :; fi; false || true; false && true; while false; do :; done; ! false; ech'\
'o end'
c bash debug-trap-T 'D:f~body~D:set -T~D:f~D:f~D:echo body~body~D:set +T~D:trap - DEBUG/0' \
  'f() { echo body; }; trap '\''echo D:$BASH_COMMAND'\'' DEBUG; f; set -T; f; set +T; trap - DEBUG'
c bash debug-trap-in-fn 'D:echo one~one~D:echo two~two~D:trap - DEBUG~three/0' \
  'f() { trap '\''echo D:$BASH_COMMAND'\'' DEBUG; echo one; }; f; echo two; trap - DEBUG; echo three'
c bash debug-trap-functrace 'D:g~D:g~D:echo g~g~D:trap - DEBUG~g/0' \
  'set -o functrace; trap '\''echo D:$BASH_COMMAND'\'' DEBUG; g() { echo g; }; g; trap - DEBUG; g'
c bash debug-declare-t 'D:f~D:f~D:echo f~f~D:trap - DEBUG/0' \
  'f() { echo f; }; declare -ft f; trap '\''echo D:$BASH_COMMAND'\'' DEBUG; f; trap - DEBUG'
c bash debug-skip 'skip me~keep/0' \
  'shopt -s extdebug; trap '\''[[ $BASH_COMMAND == echo\ skip* ]] && false || true'\'' DEBUG; echo skip me; echo keep; '\
'trap - DEBUG'
c bash errexit-builtin 'st=1~st=1/0' \
  '(set -e; true; false; echo no); echo st=$?; (set -e; f() { false; echo in; }; f; echo no); echo st=$?'
c bash errexit-cond 'in~in~end/0' \
  'set -e; f() { false; echo in; }; if f; then :; fi; f || echo or; echo end'
c bash errtrace-errexit 'E1~st=1/0' \
  '(set -eE; trap '\''echo E$?'\'' ERR; f() { false; echo no; }; f); echo st=$?'
c bash return-break-fn '5~SH: line 1: break: only meaningful in a `for'\'', `while'\'', or `until'\'' loop~no~SH: line 1: break: only meaningfu'\
'l in a `for'\'', `while'\'', or `until'\'' loop~no~2/0' \
  'f() { return 5; echo no; }; f; echo $?; for i in 1 2; do g() { break; }; g; echo no; done 2>&1; echo $i'
c bash special-builtins '0~4~ev 0~b~0/0' \
  ':; echo $?; : $((x=4)); echo $x; eval '\''echo ev $?'\''; set -- a b; shift; echo $1; . /dev/null; echo $?'
c bash shadow-colon 'colon a b~0/0' \
  ':() { echo colon "$@"; }; : a b; unset -f :; : c; echo $?'
c bash shadow-echo '<a b>~c/0' \
  'echo() { builtin echo "<$*>"; }; echo a b; unset -f echo; echo c'
c bash enable-n 'hi~st=0~back/0' \
  'enable -n echo; echo hi 2>/dev/null; echo st=$? >&2; enable echo; echo back'
c bash signal-trap-loop '1~got~2~3/0' \
  'trap '\''echo got'\'' USR1; for i in 1 2 3; do [ $i = 2 ] && kill -USR1 $$; echo $i; done'
c bash signal-trap-fn 'got 0~after 3/0' \
  'trap '\''echo got $?'\'' USR1; f() { kill -USR1 $$; return 3; }; f; echo after $?'
c bash write-error 'SH: line 1: echo: write error: No space left on device~st=1~SH: line 1: printf: write error: No space left on '\
'device~st=1/0' \
  'echo x > /dev/full; echo st=$?; printf y >/dev/full; echo st=$?'
c bash local-underscore 'z~a/0' \
  'f() { local _; true z; echo $_; }; f a; echo $_'
c bash funcnest '1~2~3~SH: line 1: f: maximum function nesting level exceeded (3)/1' \
  'FUNCNEST=3; f() { echo $1; f $(( $1 + 1 )); }; f 1; echo st=$?'
c bash arith-cmd '1~0~SH: line 1: ((: 1/0 : division by 0 (error token is "0 ")~1~3 6/0' \
  '(( 0 )); echo $?; (( 2 )); echo $?; (( 1/0 )); echo $?; (( x = 3, y = x * 2 )); echo $x $y'
c bash arith-cmd-err-trap 'E1~E1~end/0' \
  'trap '\''echo E$?'\'' ERR; (( 0 )); (( 1/0 )) 2>/dev/null; (( 5 )); echo end'
c bash arith-cmd-errexit 'st=1~st=1/0' \
  '(set -e; (( 1 )); (( 0 )); echo no); echo st=$?; (set -e; (( 1/0 )) 2>/dev/null; echo cont); echo st=$?'
c bash arith-xtrace '+ ((  i = 2  ))~+ (( j=0 ))~+ (( j<1 ))~+ :~+ (( j++  ))~+ (( j<1 ))~+ set +x/0' \
  'set -x; (( i = 2 )); for (( j=0; j<1; j++ )); do :; done; set +x'
c bash arith-values '13 8 16 -10 123456789012345679 1234567890123456789 1/0' \
  'a='\'' 12 '\''; b=010; c=0x10; d=-5; e=123456789012345678; f=1234567890123456789; g=; echo $((a+1)) $((b)) $((c)) $('\
'(d*2)) $((e+1)) $((f+0)) $((g+1))'
c bash arith-recursive '8~6/0' \
  'a=b; b=c; c=7; echo $((a+1)); x='\''1+2'\''; echo $((x*2))'
c bash arith-nounset 'SH: line 1: zz: unbound variable/127' \
  'set -u; echo $((zz+1)) 2>&1; echo after'
c bash arith-for '0~1~2~0~k0/0' \
  'for ((i=0;i<3;i++)); do echo $i; done; for ((;;)); do break; done; echo $?; for ((k=0; k<2; k++)); do (( k == '\
'1 )) && continue; echo k$k; done'
c bash arith-for-debug 'D:((i=0))~D:((i<2))~D::~D:((i++))~D:((i<2))~D::~D:((i++))~D:((i<2))~D:trap - DEBUG/0' \
  'trap '\''echo D:$BASH_COMMAND'\'' DEBUG; for ((i=0;i<2;i++)); do :; done; trap - DEBUG'
c bash arith-for-err 'SH: line 1: ((: i<1/0: division by 0 (error token is "0")~st=1/0' \
  'for ((i=0; i<1/0; i++)); do echo no; done; echo st=$?'
c bash array-elem '0 1 2 3 4 5~0 1 2 3 last~0 1 5/0' \
  'a=(); i=0; while (( i < 5 )); do a[i]=$i; (( i++ )); done; echo "${a[@]}" ${#a[@]}; a[-1]=last; echo "${a[@]}"'\
'; b=(x y); b[5]=z; echo "${!b[@]}"'
c bash array-elem-attrs '1 7~A BB~v w/0' \
  'declare -i c=(1 2); c[1]=3+4; echo "${c[@]}"; declare -u u=(a); u[1]=bb; echo "${u[@]}"; declare -A h; h[k]=v;'\
' h[k2]=w; echo "${h[k]} ${h[k2]}"'
c bash array-elem-bad 'SH: line 1: a[-9]: bad array subscript/1' \
  'a=(1); a[-9]=x; echo no'
c bash array-elem-ro 'SH: line 1: r: readonly variable/1' \
  'readonly r=(1); r[1]=2; echo st=$?'
c bash array-elem-scalar 'str t~2 6~2 q/0' \
  's=str; s[1]=t; echo "${s[@]}"; n=(); n[2*3]=six; n[$((1+1))]=two; echo "${!n[@]}"; j=1; n[j++]=q; echo $j "${n'\
'[1]}"'
c bash array-elem-ref '1 x~y x/0' \
  'a=(1 2); declare -n r=a; r[1]=x; echo "${a[@]}"; declare -n e='\''a[0]'\''; e=y; echo "${a[@]}"'
c bash array-elem-arith '2 3 5 2~1/0' \
  'a=(); (( a[2]=5, a[3]+=2 )); echo "${!a[@]} ${a[@]}"; i=1; (( a[i]++ )); echo "${a[1]}"'
c bash printf-plain '42~a-1~b-2~c-0~16~8~7~-3~SH: line 1: printf: abc: invalid number~0~SH: line 1: printf: 99999999999999999999: N'\
'umerical result out of range~9223372036854775807~st=1/0' \
  'printf -v y '\''%d'\'' 42; echo "$y"; printf '\''%s-%d\n'\'' a 1 b 2 c; printf '\''%d\n'\'' 0x10 010 '\'' 7'\'' -3 abc 999999999999999'\
'99999; echo st=$?'
c bash printf-mixed 'x%y 5	~a b~~aA~    3|~12345/0' \
  'printf '\''x%%y %i\t%s\n'\'' 5; printf -v z '\''%s'\'' "a b"; echo "$z"; printf '\''%s\n'\''; printf '\''a\x41\n'\''; printf '\''%5d|\n'\'' '\
'3; LC_NUMERIC=C printf '\''%d\n'\'' 12345'
c bash printf-escapes '\q~~7~65~SH: line 1: printf: 1.5: invalid number~1~st=1/0' \
  'printf '\''\\%s\n'\'' q; printf '\''%s'\''; echo; printf -v '\''arr[3]'\'' '\''%d'\'' 7; echo ${arr[3]}; printf '\''%d\n'\'' "'\''A" 1.5; echo '\
'st=$?'
c bash printf-warn 'SH: line 1: printf: missing hex digit for \x~a\x~SH: line 1: printf: missing unicode digit for \u~\u~SH: line '\
'1: printf: missing hex digit for \x~q\x~SH: line 1: printf: x: invalid number~01/0' \
  'printf "a\x\n"; printf "\u\n"; printf -v v "%s\x" q; echo "$v"; printf %d x; echo $?'
c bash arith-ops '4 3 4 5 10 2 0 -10 -11 3 0 8 0 1 8 40 5 2 11 9/0' \
  'i=3; echo $((i+1)) $((i++)) $i $((++i)) $((i+=5)) $((i<3?1:2)) $((!i)) $((-i)) $((~i)) $((i/3)) $((i%5)) $((2*'\
'*3)) $(( 1 && 0 )) $(( 0 || 3 )) $((x=4, x*2)) $((i<<2)) $((i>>1)) $((i&6)) $((i|1)) $((i^3))'
c bash arith-assign-attrs '5~7~SH: line 1: ro: readonly variable~st=1~9/0' \
  'declare -i n; (( n = 2 + 3 )); echo $n; declare -l l; (( l = 7 )); echo $l; readonly ro=1; (( ro = 2 )); echo '\
'st=$?; declare -n rf=tgt; (( rf = 9 )); echo $tgt'
c bash arith-wrap '-9223372036854775808 -2 9223372036854775807/0' \
  'm=9223372036854775807; echo $((m+1)) $((m*2)) $(( -m - 2 ))'
c bash local-plain '[x][unset]~g:x:2~g unset/0' \
  'a=g; f() { local a=$1 b; echo "[$a][${b-unset}]"; b=2; g; }; g() { echo "g:$a:$b"; }; f x; echo "$a ${b-unset}'\
'"'
c bash local-export 'unset~1~e=2~1/0' \
  'export e=1; f() { local e; echo "${e-unset}"; env | grep -c '\''^e='\''; local e=2; env | grep '\''^e='\''; }; f; echo $e'
c bash local-allexport 'q=5/0' \
  'set -a; f() { local q=5 r; env | grep -E '\''^(q|r)='\''; }; f; set +a'
c bash local-again '1~3/0' \
  'f() { local a=1; local a; echo "${a-unset}"; local a=2 a=3; echo $a; }; f'
c bash local-ro 'SH: line 1: local: ro: readonly variable~1~1/0' \
  'readonly ro=1; f() { local ro=2; echo $?; }; f; echo $ro'
c bash local-tmp 'tmp~unset/0' \
  'f() { local t; echo "${t-unset}"; t=9; }; t=tmp f; echo "${t-unset}"'
c bash local-nameref '5 1~1 1/0' \
  'g=1; declare -n r=g; f() { local r=5; echo "$r $g"; }; f; echo "$r $g"'
c bash local-attrs '1+1~4~3/0' \
  'declare -i n=3; f() { local n=1+1; echo $n; local -i m=2+2; echo $m; }; f; echo $n'
c bash local-outside 'SH: line 1: local: can only be used in a function~st=1/0' \
  'local a=1; echo st=$?'
c bash local-declare-p 'declare -- a="1"~declare -- b~declare -- a="1"~declare -- b/0' \
  'f() { local a=1 b; declare -p a b; local -p; }; f'
c bash local-unset 'unset~g/0' \
  'f() { local a=1; unset a; echo "${a-unset}"; }; a=g; f; echo $a'
c bash local-nested 'g:g~f:f/0' \
  'f() { local a=f; g; echo "f:$a"; }; g() { local a=g; echo "g:$a"; a=h; }; f'
c bash local-array-name 'x~1 2/0' \
  'a=(1 2); f() { local a=x; echo "${a[@]}"; }; f; echo "${a[@]}"'
c bash local-badname 'SH: line 1: local: `1a=2'\'': not a valid identifier~st=1~SH: line 1: local: `a-b'\'': not a valid identifier~st=1/0' \
  'f() { local 1a=2; echo st=$?; local a-b; echo st=$?; }; f'
c bash local-upper ':/0' \
  'f() { local PATH=/nonexistent; type -P ls; local IFS=:; echo "$IFS"; }; f'
c bash local-functrace 'D:set -T~D:f~D:f~D:local x=1~D:echo $x~1~D:set +T~D:trap - DEBUG/0' \
  'f() { local x=1; echo $x; }; trap '\''echo D:$BASH_COMMAND'\'' DEBUG; set -T; f; set +T; trap - DEBUG'
c bash redir-builtin 'a~st=0~f~st=3 f/0' \
  'echo a >&2 2>&1; echo b > /dev/null; echo st=$?; f() { echo f; return 3; }; f >&2; echo st=$? $_'
c bash redir-xtrace '+ echo t~+ : x~+ set +x/0' \
  'set -x; echo t >/dev/null; : x >/dev/null; set +x'
c bash redir-fail 'SH: line 1: /nonexistent/dir/f: No such file or directory~st=1~SH: line 1: /nonexistent: No such file or direc'\
'tory~st=1/0' \
  'echo x > /nonexistent/dir/f; echo st=$?; f() { :; }; f < /nonexistent; echo st=$?'
c bash redir-err-trap 'E1~E1~end/0' \
  'trap '\''echo E$?'\'' ERR; false >/dev/null; test -z x 2>/dev/null; echo end'
c bash redir-exec-fn 'myexec hi~end/0' \
  'exec() { echo myexec "$@"; }; exec 3>/dev/null hi; unset -f exec; echo end'
c bash redir-errexit 'st=1/0' \
  '(set -e; false > /dev/null; echo no); echo st=$?'
c bash redir-special '0~2~st=2/0' \
  ': > /dev/null; echo $?; eval '\''echo ev'\'' > /dev/null; set -- a b > /dev/null; echo $#; return 2>/dev/null; echo '\
'st=$?'
c bash redir-pipestatus '0~1 false/0' \
  'true > /dev/null; echo ${PIPESTATUS[@]}; false 2>/dev/null; echo ${PIPESTATUS[@]} $_'
c bash redir-group-fd 'in~err~x/0' \
  '{ echo in; echo err >&2; } 2>&1 | cat; echo x 3>&1 >&3'
c bash assign-decl 'declare -- a~declare -- b="1"~declare -- a="zz"~declare -- x="3"~y=1/0' \
  'f() { local a b; b=1; declare -p a b; read -r a <<< "zz"; declare -p a; }; f; declare x; x=3; declare -p x; de'\
'clare -x y; y=1; env | grep ^y='
c bash afor-jumps '0~2~3 0~0/0' \
  'for ((i=0;i<5;i++)); do (( i == 1 )) && continue; (( i == 3 )) && break; echo $i; done; echo $i $?; for ((;i<4'\
';)); do false; ((i++)); done; echo $?'
c bash afor-nested '00~10~00/0' \
  'for ((j=0;j<2;j++)); do for ((k=0;k<3;k++)); do (( k==1 )) && continue 2; echo $j$k; done; done; for ((j=0;j<3'\
';j++)); do for ((k=0;k<3;k++)); do break 2; done; done; echo $j$k'
c bash afor-return '3~1/0' \
  'f() { for ((;;)); do return 3; done; }; f; echo $?; g() { for ((i=0;i<3;i++)); do false; done; }; g; echo $?'
c bash afor-empty '0 1~0/0' \
  'false; for ((i=0;i<0;i++)); do :; done; echo $? ${PIPESTATUS[@]}; true; for ((i=5;i<3;)); do :; done; echo $?'
c bash afor-status '1~3/0' \
  'for ((i=0;i<2;i++)); do false; done; echo $?; for ((i=0;i<2;i++)); do (exit 3); done; echo $?'
c bash afor-errexit '0~st=1/0' \
  '(set -e; for ((i=0;i<3;i++)); do (( i < 1 )) || false; echo $i; done; echo no); echo st=$?'
c bash afor-err-trap 'E1~E1~end/0' \
  'trap '\''echo E$?'\'' ERR; for ((i=0;i<2;i++)); do false; done; for ((i=0;i<1/0;i++)); do :; done 2>/dev/null; echo '\
'end'
c bash afor-expand '012~2/0' \
  'n=3; for ((i=0;i<n;i++)); do echo -n $i; done; echo; m=2; for ((i=$m;i<$n;i++)); do echo $i; done'
c bash afor-break-bad 'SH: line 1: break: 0: loop count out of range~st=1/0' \
  'for ((i=0;i<2;i++)); do break 0; echo after; done; echo st=$?'
c bash afor-cont-cond '3/0' \
  'i=0; while (( i < 3 )); do for ((k=0;k<2;k++)); do ((i++)); continue 2; done; done; echo $i'
c bash afor-dollar-q '1/0' \
  'false; for ((i=0;i<1;i++)); do echo $?; done'
c bash cond-numbers 'y~oct~sp~neg~x0~SH: line 1: [[: 1/0: division by 0 (error token is "0")~st=1~12 0 10/0' \
  '[[ 5 -lt 10 ]] && echo y; [[ 010 -eq 8 ]] && echo oct; [[ " 3" -eq 3 ]] && echo sp; [[ -3 -lt 0 ]] && echo neg'\
'; [[ x -eq 0 ]] && echo x0; [[ 1/0 -eq 1 ]]; echo st=$?; echo $(( 12 )) $(( -0 )) $(( 0012 ))'
c bash arith-many-exprs '3 5 7 9 11 ~5 7766279631452241919/0' \
  'for i in 1 2 3 4 5; do e="$i * 2 + 1"; echo -n "$(( e )) "; done; echo; x=5; echo $(( x )) $(( 999999999999999'\
'99999 ))'
# a key with a byte 1, 2 or 127 is that key in arithmetic and in [[ -v ]] too (GNU bash 5.3 loses the 1 there, and finds
# no 127: the values here are those of ${m[$k]})
for byte in 001 002 177; do
  c bash "key-byte-$byte" '5 5 1~set yes 5~7~6~9 x/0' "k=\$'a\\$byte]b'; declare -A m; m[\$k]=1; (( m[\$k] += 4 ))
    echo \$((m[\$k])) \${m[\$k]} \${#m[@]}; [[ -v m[\$k] ]] && echo set \$([[ m[\$k] -eq 5 ]] && echo yes) \$((m[\$'a\\$byte]b']))
    shopt -s assoc_expand_once; (( m[\$k]++, ++m[\$k] )); echo \${m[\$k]}
    k=\$'a\\$byte'; m[\$k]=5; v=(1 2 3 4 5 6 7 8); echo \$((v[m[\$k]]))
    read m[\$k] <<< 9; echo \${m[\$k]} \$(printf -v m[\$k] x; echo \${m[\$k]})"
done
# (the same in let's subscript of a subscript, whose quotes come off twice; GNU bash 5.3 finds m[xy])
c bash let-key-001 '15 10/0' 'declare -A m; m[$'"'x\001y'"']=5 m[xy]=7 m["a\b"]=0; v=(10 11 12 13 14 15 16 17)
  let '"'r=v[m[\"x'\$'\001''y\"]]' 's=v[m[\"a\\\\b\"]]'"'; echo $r $s'
exit $bad

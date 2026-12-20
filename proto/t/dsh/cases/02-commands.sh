# SPDX-License-Identifier: MIT

# run { }: commands
t run-text "[hi there]/0" <<'E'
val r = run { echo   hi   there }
println("[$r]")
E
t run-stmt "a b/0" <<'E'
run {
  echo a
  echo b
}
E
t run-fail "s:1: false: exit status 1/1" <<'E'
run { false }
E
t run-values "x y|z one-arg/0" <<'E'
val xs = ["x", "y|z"]
val s = "one-arg"
run { echo $xs }
run { printf '%s\n' "$s" }
E
t run-list-one-per-arg "3/0" <<'E'
val files = ["a b", "c", "d"]
println(run { printf '%s\n' $files | wc -l }.trim())
E
t run-ok "yes no/0" <<'E'
if (run { true }.ok()) print("yes ")
if (!run { grep -q x /dev/null }.ok()) println("no")
E
# grep -o, grep -w and sed s///N search on along a line from an offset (REG_STARTEND; where the C library has none, as
# musl, core/vp.c's vp_regexec: without it grep -o looped for good)
t grep-sed-along "ab ab ab foo foo 1 a.X.a baa/0" <<'E'
println(run { printf 'ab ab ab\n--\n' | grep -o 'a.' }.text())
println(run { printf 'foo\n--\nfoofoo foo\n' | grep -ow foo }.text())
println(run { printf 'foo\n--\n' | grep -c '\w' }.text())
println(run { printf 'a.a.a\n' | sed 's/a/X/2' }.text())
println(run { printf 'aaa\n' | sed 's/^a/b/g' }.text())
E
# one regex engine on every C library (third_party/freebsd-regex): the same answers on glibc and musl. sh NAME WANT
# runs the script from stdin as sh (lines joined by spaces)
sh_() { tn=$1 tw=$2; cat > s.sh; got=$(timeout 15 "$D" s.sh </dev/null 2>&1; echo "/$?"); got=$(printf %s "$got" | tr '\n' ' ' | sed 's, */\([0-9]*\) *$,/\1,')
  if [ "$got" = "$tw" ]; then echo "ok $tn"; else echo "BAD $tn: want '$tw' got '$got'"; bad=1; fi; }
# leftmost-longest, back-references in BRE and ERE, GNU \w \b \< \> \B \` after an offset (REG_STARTEND sees the
# character before it), an empty match after a match, grep -o and -w
sh_ regex-posix "abcd aa aa X |ab |cd |ab| |cd| ab| cd| a-b-c Xaa x_y_ xaxcxaxcx two one foo,foo, 1,22,333, abc/0" <<'E'
printf 'abcd\n' | grep -oE 'ab|abcd'
printf 'aa\nab\n' | grep -E '(a)\1'
printf 'aa\nab\n' | grep '\(a\)\1'
printf 'abab\n' | sed -E 's/(ab)\1/X/'
printf 'ab cd\n' | sed 's/\</|/g'
printf 'ab cd\n' | sed 's/\b/|/g'
printf 'ab cd\n' | sed 's/\>/|/g'
printf 'abc\n' | sed 's/\B/-/g'
printf 'aaa\n' | sed 's/\`a/X/g'
printf 'xay\n' | sed -E 's/a|$/_/g'
printf 'abcabc\n' | sed 's/b*/x/g'
printf 'one two\n' | sed -E 's/(\w+) (\w+)/\2 \1/'
printf 'foo foobar barfoo foo\n' | grep -ow foo | tr '\n' ,; echo
printf 'a1b22c333\n' | grep -oE '[0-9]+' | tr '\n' ,; echo
expr abcabc : '\(abc\)\1'
E
# UTF-8: a byte that is no UTF-8 is matched by nothing but itself (the line still matches up to it, as glibc), . is
# one character, case and \w know é; \>$ and \b\b (word boundary and line end at one place); . does not match NUL
sh_ regex-utf8 "X370cd 0 1 |ab370cd| ÄB É,é, héllo,wörld, 1 1 1 x 1/0" <<'E'
export LC_ALL=C.UTF-8
printf 'ab\370cd\n' | sed 's/^a.*/X/' | od -An -c | tr -d ' \\n\n'; echo
printf 'ab\370cd\n' | grep -c 'b.c'
printf 'ab\370cd\n' | grep -c "$(printf 'b\370c')"
printf 'ab\370cd\n' | sed 's/\b/|/g' | od -An -c | tr -d ' \\n\n'; echo
printf '\303\204B\n' | grep -i "$(printf '\303\244b')"
printf '\303\211t\303\251\n' | grep -io "$(printf '\303\251')" | tr '\n' ,; echo
printf 'h\303\251llo w\303\266rld\n' | grep -o '\w*' | tr '\n' ,; echo
printf 'x\303\251y\n' | grep -c '^x.y$'
printf 'x\303\251y\n' | LC_ALL=C grep -c '^x..y$'
printf 'ab x\n' | grep -c 'x\>$'
printf 'ab x\n' | grep -o '\w\b\b$'
# . matches NUL, as in GNU grep -a (glibc's regexec would not)
printf 'a\000b\n' | grep -ac 'a.b'; true
E
# back-references to an alternation, + with an empty last pass, . before a literal after é (the engine's must-string
# start), glibc's messages, a deep back-reference that fails instead of overflowing the stack
sh_ regex-engine "aa bb ab 1 1 Invalid regular expression Unmatched ( or \( Unmatched \{ Invalid back reference 1 grep:"\
" regular expression: Memory exhausted 2/0" <<'E'
printf 'aa\nab\nbb\n' | grep -E '(a|b)\1'
printf 'aabab\n' | sed -E 's/^()(aab|a?.?)+\1$/\2/'
printf 'r\303\251sum\303\251\n' | LC_ALL=C.UTF-8 grep -cE 'r.sum.'
printf 'r\303\251sum\303\251\n' | LC_ALL=C.UTF-8 grep -c '.su'
grep '[' /dev/null 2>&1 | sed 's/.*: //'
grep -E '(' /dev/null 2>&1 | sed 's/.*: //'
printf 'a{b\n' | sed -E 's/a{b/X/' 2>&1 | sed 's/.*: //'
grep '\1' /dev/null 2>&1 | sed 's/.*: //'
awk 'BEGIN { s = "a"; for (i = 0; i < 12; i++) s = s s; print s s }' > big
grep -c '^\(.*\)\1$' big
awk 'BEGIN { s = "a"; for (i = 0; i < 17; i++) s = s s; print s s }' > big
grep -c '^\(.*\)\1$' big; echo $?
E
# the regex review: a start inside a character (sed's s///g steps a byte after an empty match), a
# back-reference to a group of another branch (it read before the string), a byte that is no UTF-8 inside é, a
# back-reference that backtracks too long (REG_ESPACE ends the utility, status 2), a {0} group's back-reference,
# case-insensitive back-references, BRE x*\? and x\{2\}\+ as glibc, grep -o past an empty match the engine found
# after a character it skipped (the search began inside 😀)
sh_ regex-review "[éa b|É|b|A Invalid back reference 2 0 grep: regular expression: Memory exhausted 2 0 1 1 Y Y emoji here/0" <<'E'
export LC_ALL=C.UTF-8
printf '\303\251a\n' | sed 's/\</[/g'
printf 'b\303\211bA\n' | sed 's/\B/|/g'
printf 'b\n' | grep -oE '()x|\1' 2>e; r=$?; sed 's/.*: //' e; echo $r
printf 'caf\303\251\n' | grep -c "$(printf '\251')"
printf 'ab%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 > s; echo c >> s
grep -cE '(.*)+\1' s; echo $?
printf 'aa\n' | grep -cE '(a*){0}a\1'
printf 'aA\n' | grep -ci '\(a\)\1'
printf 'b\n' | grep -c 'x*\?'
printf 'xxxx\n' | sed 's/x\{2\}\+/Y/'
printf 'xxy\n' | sed 's/x*\?y/Y/'
printf 'emoji \360\237\230\200 here\n' | grep -o '[[:alpha:]]*'
E
# a second review, against GNU grep, sed and bash: an alternation's group takes the first branch after which the
# rest matches (glibc), a negated set ignoring case holds a character only when no case of it is in the set, [:upper:]
# ignoring case is [:alpha:], back-references ignoring case compare either case (Σς), grep -w tries only word starts
# (a long run of digits before a letter was cubic)
sh_ regex-gnu "http s://example a|bb 1 Éé 中 1 22/0" <<'E'
export LC_ALL=C.UTF-8
printf 'https://example\n' | sed -E 's#^(http|https)(.*)#\1 \2#'
printf 'abb\n' | sed -E 's/(a|ab)(b*)$/\1|\2/'
printf '\303\211\303\251\n' | grep -Eio '[^[:upper:]]+'; echo $?
printf '\303\211\303\251\n' | sed 's/[^[:upper:]]/X/Ig'
printf '\344\270\255\n' | grep -iEo '[[:upper:]]+'
printf '\316\243\317\202\n' | grep -ciE '(.)\1'
awk 'BEGIN { while (i++ < 20000) printf "1"; print "x 22" }' | grep -Eow '[0-9]+'
E
# an optional or repeated alternation reads its branches in order too ((http|https)?, (a|ab)*), an
# empty first branch is tried after the second, x{1,n}'s first copy takes the most, . matches NUL; a long line is
# still read in linear time (each choice reads on only until the options differ)
sh_ regex-gnu2 "[http][s://e] [a][b] [a][b] [ab][] [+49][123] [aaaa] [a]  78 78 78 78 78 0a  58 0a [b][5]/0" <<'E'
export LC_ALL=C.UTF-8
echo https://e | sed -E 's/^(http|https)?(.*)$/[\1][\2]/'
echo ab | sed -E 's/^(a|ab)?(.*)$/[\1][\2]/'
echo aab | sed -E 's/^(a|ab)*(.*)$/[\1][\2]/'
echo ab | sed -E 's/^(ab|a)?(.*)$/[\1][\2]/'
echo +49123 | sed -E 's/^(|\+49)(.*)$/[\1][\2]/'
echo aaaa | sed -E 's/^(a*a){1,2}$/[\1]/'
echo aaaa | sed -E 's/^(a*a){0,2}(a)$/[\1]/'
printf 'ab\0cd\n' | sed 's/./x/g' | od -An -tx1
printf 'a\0b\n' | sed -E 's/a.b/X/' | od -An -tx1
awk 'BEGIN { while (i++ < 100000) printf "ab"; print "" }' | sed -E 's/^(a|b)*(.*)$/[\1][\2]/' | awk '{ print substr($0, 1, 3) "[" length($0) "]" }'
E
# the GNU submatch reading is bounded by the work of the match itself (then the old reading): long lines, a
# 40-word alternation, nested stars, 200 alternatives; each well under the 15 s limit (about 3 s in all)
sh_ regex-gnu-time "z ab 1 word02 [x] [] x/0" <<'E'
export LC_ALL=C.UTF-8
awk 'BEGIN { while (i++ < 250000) printf "x=1,"; print "z" }' | sed -E 's/^([^,]*,)*(.*)$/\2/'
awk 'BEGIN { while (i++ < 200000) printf "ab"; print "" }' | sed -E 's/^(a*b)*$/\1/'
w=$(awk 'BEGIN { for (i = 1; i <= 40; i++) printf "%sword%02d", (i > 1 ? "|" : ""), i }')
awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "word%02d word%02d word%02d tail\n", i % 40 + 1, i * 7 % 40 + 1, i * 3 % 40 + 1 }' > wl
sed -E "s/^(($w) )+(.*)\$/\\3/" wl | sort -u | wc -l | tr -d ' '
sed -E "s/($w) ($w)/\\2 \\1/g" wl | awk 'NR == 1 { print $2 }'
awk 'BEGIN { printf "x"; while (i++ < 20000) printf "a"; print "" }' | sed -E 's/^.*(a*d|x)a*$/[\1]/'
p=$(awk 'BEGIN { for (i = 1; i <= 200; i++) printf "%sa*x", (i > 1 ? "|" : "") }')
awk 'BEGIN { while (i++ < 50000) printf "a"; print "" }' | sed -E "s/^($p|a*)(.*)\$/[\\2]/"
n=$(awk 'BEGIN { for (i = 0; i < 300; i++) printf "("; printf "a"; for (i = 0; i < 300; i++) printf ")*" }')
echo aaa | sed -E "s/^$n\$/x/"
rm -f wl
E
t run-status "3/0" <<'E'
println(run { sh -c 'exit 3' }.status())
E
t run-lines "2:b/0" <<'E'
var n = 0
var last = ""
for (l in run { printf 'a\nb\n' }.lines()) { n++; last = l }
println("$n:$last")
E
t run-expr "4/0" <<'E'
println(run { echo ${2 + 2} })
E
t run-mods "in /tmp/0" <<'E'
println("in " + run { pwd }.cwd("/tmp").text())
E
t run-env "clang/0" <<'E'
println(run { sh -c 'echo $CC' }.env([CC: "clang"]).text())
E
t run-input "a b/0" <<'E'
println(run { sort }.input("b\na\n").lines().joinToString(" "))
E
t run-ignored-answer "s:1:1: the answer of .ok() is ignored [E24]/2" <<'E'
run { true }.ok()
E
t run-refused "s:1:7: 'cd' is not a command here; use .cwd(dir) on the block [E19]/2" <<'E'
run { cd /tmp }
E
t run-catch "caught 1/0" <<'E'
try { run { false } } catch (e) { println("caught", e.status) }
E
t run-braces "{} x/0" <<'E'
run { echo {} '}' | tr -d "'" | head -c 2 }
println(" x")
E
t run-nested "n=3/0" <<'E'
println(run { echo n=$(echo 3) })
E
t env "v/0" <<'E'
env.DSH_T = "v"
println(run { sh -c 'echo $DSH_T' })
E

t run-stream "a b c 3 broke/0" <<'E'
var n = 0
for (l in run { printf 'a\nb\nc\n' }) { n++; print(l + " ") }
println(n)
for (l in run { yes }) { if (l == "y") break }
println("broke")
E
t run-stream-fail "x s:1: sh: exit status 3 note: a streamed command's standard input is closed: if it reads one, give it .input(text)/3" <<'E'
for (l in run { sh -c 'echo x; exit 3' }) println(l)
E

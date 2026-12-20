# SPDX-License-Identifier: MIT

# dialectsh --check (spec/10 "Checking a script"): every error of the names in one run, file:line:col; nothing runs
ck check-names "s:1:9: unknown name 'undefinedOne' [D5] s:4:11: unknown name 'nope' [D5] s:5:14: unknown name 'alsoNope'"\
" [D5] s:7:5: 'a' is already declared in this block [D3] s:11:15: unknown name 'missing' [D5] s:13:11: unknown name 'h' [D5]"\
" s:14:1: unknown name 'x' [D5]/1" <<'E'
val a = undefinedOne + 1
println(a)
fun f(x) {
  val y = nope(x)
  return y + alsoNope
}
val a = 2
run { touch ran1 }
for (i in 0..2) {
  if (i == 1) break
  println(i + missing)
}
fun g() = h()
x = 3
E
t check-ran-nothing "no/0" <<'E'
println(if (File("ran1").exists()) "ran" else "no")
E
# a failed declaration still declares its name: the uses after it are not errors too
ck check-decl-recovers "s:1:9: unknown name 'nope' [D5]/1" <<'E'
val a = nope
println(a)
E
# with the names right, the errors of the code (D36, D24 …), each statement once
ck check-code "s:3:3: the value of .sorted() is dropped: it gives a new value and changes nothing; keep it (x = x.sorted(…))"\
" or use it [D36] s:6:9: 'f' gives no value (its { } body has no return with a value); call it as a statement [D24]/1" <<'E'
val n = 1
fun f(xs) {
  xs.sorted()
}
onExit { run { touch ran2 } }
println(f([1]))
E
# clean: nothing printed, status 0, and nothing ran (not the top level, not onExit, not a default)
ck check-clean "/0" <<'E'
fun f(x = run { touch ran3 }.text()) = x
onExit { run { touch ran3 } }
run { touch ran3 }
println(f())
E
t check-clean-ran-nothing "no/0" <<'E'
println(if (File("ran2").exists() || File("ran3").exists()) "ran" else "no")
E
# a syntax error: the first one only (the parse does not go on after it)
ck check-syntax "s:2:13: expected an expression, found ')' [D2]/1" <<'E'
val a = nope
println(1 + )
val b = alsoNope
E
ck check-level3-onexit "s:1:1: onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a"\
" signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal)/1" --untrusted=3 <<'E'
onExit { println("bye") }
E
ck check-level2-onexit "/0" --untrusted <<'E'
onExit { println("bye") }
E
got=$(timeout 15 "$D" --check nosuch.dsh 2>&1; echo "/$?")
case $got in
  *"nosuch.dsh: cannot open"*/2) echo "ok check-unreadable";;
  *) echo "BAD check-unreadable: $got"; bad=1;;
esac
# the check loads the code (Lua's limits); level 3's onExit refusal comes with the
# other errors; dsh-dsh checks a file without .dsh as it runs one; -c is refused; a file that is not dsh is not read
"$D" --dialect lua -c 'print("fun big() {")
for i = 0, 209 do print("  val v"..i.." = "..i) end
print("  return v0 }")
print("println(big())")' | ck check-lua-limit "s:201:3: too many names in one function (more than 200); split it into smaller functions/1"
ck check-level3-onexit-more "s:1:1: onExit (anywhere in the script) is not available to untrusted scripts (level 3): after a"\
" signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal) s:2:9: unknown"\
" name 'nope' [D5]/1" --untrusted=3 <<'E'
onExit { println(1) }
val y = nope
E
printf 'val x = nope\n' > noext; ln -sf "$D" dsh-dsh
got=$(timeout 15 ./dsh-dsh --help 2>&1) && case $got in
  *"POSIX sh"*|*"--install-links"*|*"--dialect"*) false;;
  *"Runs dialectsh script only"*) echo "ok help-dsh-dsh";;
  *) false;;
esac || { echo "BAD help-dsh-dsh: $got"; bad=1; }
got=$(timeout 15 ./dsh-dsh --check noext 2>&1; echo "/$?"); [ "$got" = "noext:1:9: unknown name 'nope' [D5]
/1" ] && echo "ok check-dsh-dsh" || { echo "BAD check-dsh-dsh: $got"; bad=1; }
got=$(timeout 15 "$D" --check -c 'println(1)' 2>&1; echo "/$?")
case $got in
  *"--check takes files, not -c"*/2) echo "ok check-dashc";;
  *) echo "BAD check-dashc: $got"; bad=1;;
esac
# at level 3 the check loads the code beside the onExit refusal; dsh-sh and dsh-dsh hold
# --check to the dialects they run (a .dsh file through dsh-sh, --dialect sh through dsh-dsh, as they run them)
"$D" --dialect lua -c 'print("onExit { println(1) }")
print("fun big() {")
for i = 0, 209 do print("  val v"..i.." = "..i) end
print("  return v0 }")' | ck check-level3-onexit-limit "s:1:1: onExit (anywhere in the script) is not available to untrusted"\
" scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on"\
" a signal) s:202:3: too many names in one function (more than 200); split it into smaller functions/1" --untrusted=3
ln -sf "$D" dsh-sh; printf 'println(1)\n' > okc.dsh
for c in "./dsh-dsh --dialect bash --check noext|only dialectsh script/2" \
    "./dsh-sh --dialect dsh --check okc.dsh|only sh/2" \
    "./dsh-sh --check okc.dsh|/0" \
    "./dsh-dsh --dialect sh --check okc.dsh|/0"; do
  got=$(timeout 15 ${c%%|*} 2>&1; echo "/$?"); got=$(printf %s "$got" | tr -d '\n')
case $got in
  *"${c#*|}") echo "ok check-one-dialect [${c%%|*}]";;
  *) echo "BAD check-one-dialect [${c%%|*}]: $got"; bad=1;;
esac
done
mkfifo nodsh.fifo; got=$(timeout 5 "$D" --dialect sh --check nodsh.fifo 2>&1; echo "/$?"); rm -f nodsh.fifo
case $got in
  *"--check reads dialectsh script"*/2) echo "ok check-not-read";;
  *) echo "BAD check-not-read: $got"; bad=1;;
esac
# --check also checks the text of sh { }, re { }, make { } and jq { } (the
# fixed parts of a block with values: a value's place holds an empty group in a re, its variable in jq), each error at
# its place in the .dsh file, at every level; nothing runs. Columns count characters ("é" is one)
cat > blk.dsh <<'E'
val s = "é" + nope
sh { touch ranblk; if true; then echo; }
val n = 3
val r = re { a${n}(b }
val rv = re { x+ }
val r3 = re {
  a ${rv}   # a comment (b
  (?<g>a)(?<g>b) }
val c = re { a\Cb }
val j = jq(n) { .a + ${n} | $nope }
sh {{ echo "}" ; done }}
make {
all:
	echo ok
endif
}
val nope2 = 1
val k = jq { $nope2 }
println("ü" + undefinedTwo)
E
BLKW="s:1:15: unknown name 'nope'; did you mean 'nope2'? [D5] s:2:1: sh: syntax error: end of file unexpected (expecting"\
" \"fi\") s:4:20: re: missing closing parenthesis s:8:15: re: two named subpatterns have the same name (PCRE2_DUPNAMES not"\
" set) s:9:15: re: \\C (one byte) is not allowed; positions count characters s:10:29: jq: \$nope is not defined s:11:1: sh:"\
" syntax error: \"done\" unexpected s:15:1: make: extraneous 'endif' s:18:14: \$nope2 in jq { } is jq's own variable (not"\
" defined here), not the script's nope2; a script value goes in as \${nope2} [Q2] s:19:15: unknown name 'undefinedTwo' [D5]/1"
ck check-blocks "$BLKW" < blk.dsh
ck check-blocks/2 "$BLKW" --untrusted < blk.dsh
ck check-blocks/3 "$BLKW" --untrusted=3 < blk.dsh
t check-blocks-ran-nothing "no/0" <<'E'
println(if (File("ranblk").exists()) "ran" else "no")
E
# good blocks, values in a re and a jq filter, a fence, an indented make block: nothing told
cat > blk.dsh <<'E'
val n = 2
val rv = re { x+ }
val r = re { ^a${rv}${n}$ }
val r2 = re {
  a  # c (
  b+
}
val j = jq(n) { [.[]? | . + ${n}] | length }
sh { echo "}" ; echo a }
sh {{ echo "{" }}
make {
  all:
	echo ok
}
println(r, j)
E
ck check-blocks-clean "/0" < blk.dsh
ck check-blocks-clean/2 "/0" --untrusted < blk.dsh
ck check-blocks-clean/3 "/0" --untrusted=3 < blk.dsh
# O3: the findings are on stdout, stderr stays empty
printf 'val a = nope\n' > so.dsh; got=$(timeout 15 "$D" --check so.dsh 2>err.txt; echo "/$?"); [ "$got" = "so.dsh:1:9: unknown name 'nope' [D5]
/1" ] && [ ! -s err.txt ] && echo "ok check-stdout" || { echo "BAD check-stdout: $got $(cat err.txt)"; bad=1; }
# an empty jq { } is told as jq tells it, not an internal error (t/fuzz/frontends.sh)
ck check-jq-empty "s:1:20: jq: Top-level program not given (try \".\")/1" <<'E'
println(jq([a:1]) { })
E
# !! at the start of a line is no postfix of the line above: it made a block of several commands an expression whose
# Lua did not load (t/fuzz/frontends.sh)
ck check-nn-newline "s:4:1: expected an expression, found '!!' [D2]/1" <<'E'
run {
  echo a
  echo b }
!!
E

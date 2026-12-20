# SPDX-License-Identifier: MIT
# Diagnostics a newcomer meets (diag1219, spec/10 "Error messages"): one script per compile-time code that a script can
# reach (D20 is the prompt's own; D10 is not used), a few run-time errors, and the excerpt under a compile error.
# The t helper drops the excerpt's lines; tx compares the whole of stderr, excerpt included.

t diag-d1-unfinished-string 's:1:9: unfinished string; a "…" string ends on its line, """…""" may span lines '\
'[D1]/2' <<'E'
val s = "abc
E
t diag-d2-expected-found 's:1:12: expected an expression, found '\''*'\'' [D2]/2' <<'E'
val x = 1 +* 2
E
t diag-d2-end-of-script 's:1:13: expected an expression, found the end of the script [D2]/2' <<'E'
val x = (1 +
E
t diag-d3-declared-twice 's:2:5: '\''x'\'' is already declared in this block [D3]/2' <<'E'
val x = 1
val x = 2
E
t diag-d4-assign-val 's:2:1: '\''x'\'' is a val; only a var can be assigned: declare it var x to change it [D4]/2' <<'E'
val x = 1
x = 2
E
t diag-d5-unknown-name 's:1:9: unknown name '\''foo'\'' [D5]/2' <<'E'
println(foo)
E
t diag-d6-empty-template 's:1:11: empty ${ }: put a name or an expression inside it, as in ${x} [D6]/2' <<'E'
println("${}")
E
t diag-d7-unknown-escape 's:1:10: unknown escape '\''\q'\''; the escapes are \n \t \r \b \0 \\ \" \'\'' \$ and \uXXXX (a '\
'backslash itself is \\) [D7]/2' <<'E'
println("\q")
E
t diag-d8-too-many 's:2:10: too many arguments: fun f(a) takes 1, not 2 [D8]/2' <<'E'
fun f(a) = a
println(f(1, 2))
E
t diag-d8-missing 's:2:10: no argument for '\''b'\'': fun f(a, b) [D8]/2' <<'E'
fun f(a, b) = a
println(f(1))
E
t diag-d9-list-key 's:1:14: a list cannot hold '\''key: value'\''; a map is written [a: 1, b: 2], a list [1, 2] '\
'[D9]/2' <<'E'
val l = [1, a: 2]
E
t diag-d11-prefix-increment 's:2:1: '\''++'\'' goes after a name, as a statement of its own: x++ (or x += 1) [D11]/2' <<'E'
var x = 1
++x
E
t diag-d12-one-statement 's:1:11: one statement per line; put '\'';'\'' between statements [D12]/2' <<'E'
val x = 1 val y = 2
E
t diag-d13-if-value 's:1:9: an if used as a value needs an else: if (c) a else b [D13]/2' <<'E'
val x = if (true) 1
E
t diag-d14-block-brace 's:2:1: the '\''{'\'' of a block stands on the line of its name [D14]/2' <<'E'
val r = sql(sqlite.memory())
{ select 1 }
E
t diag-d15-val-no-value 's:1:5: a val needs a value: val x = … [D15]/2' <<'E'
val x
E
t diag-d16-break-outside 's:1:1: '\''break'\'' outside a loop [D16]/2' <<'E'
break
E
t diag-d17-return-lambda 's:1:11: no return in a lambda; its last expression is its value [D17]/2' <<'E'
val f = { return 1 }
E
t diag-d18-try-alone 's:1:1: try needs catch or finally: try { … } catch (e) { … } [D18]/2' <<'E'
try { println(1) }
E
t diag-d19-assign-target 's:1:3: only a name, x[i] or x.name can be assigned [D19]/2' <<'E'
1 = 2
E
t diag-d21-else-last 's:4:3: else must be the last branch of a when [D21]/2' <<'E'
val x = 1
when (x) {
  else -> println(1)
  1 -> println(2)
}
E
t diag-d22-no-method 's:2: a string has no method '\''nosuch'\''/1' <<'E'
val s = "a"
println(s.nosuch())
E
t diag-d23-value-lost 's:2:3: the value of this line is lost: a function with { } gives a value only by return; '\
'write '\''return …'\'', or '\''fun f(…) = …'\'' [D23]/2' <<'E'
fun f(): Int {
  1 + 1
}
E
t diag-d24-no-value 's:2:9: '\''f'\'' gives no value (its { } body has no return with a value); call it as a '\
'statement [D24]/2' <<'E'
fun f() { println(1) }
val x = f()
E
t diag-d25-empty-branch 's:1:1: an empty branch of an if used as a value; its value would be null [D25]/2' <<'E'
val x = if (true) { } else { 1 }
E
t diag-d26-before-definition 's:2:11: '\''Q'\'' is used before its definition on line 3; a function in a block exists '\
'from its definition on (the functions of a block may call each other) [D26]/2' <<'E'
fun main() {
  println(Q(1))
  data class Q(val a)
}
E
t diag-d27-catch-unreached 's:1:34: this catch is never reached: the catch above it has no kind and takes every '\
'error [D27]/2' <<'E'
try { println(1) } catch (e) { } catch (e: Foo) { }
E
t diag-d28-try-value 's:1:1: this lambda ends in a try where the try gives a value and the catch gives none, so '\
'the lambda'\''s value would be a quiet null when it fails; end the catch with a value (null if that is meant) '\
'[D28]/2' <<'E'
val xs = [1].map { try { it.toString().toInt() } catch (e) { println(e) } }
E
t diag-d29-parens-command 's:1:1: parentheses do not capture a command'\''s output: write run { … }.text() for the '\
'output, or drop the parentheses to run it [D29]/2' <<'E'
(run { echo hi })
E
t diag-d30-split-one 's:1:15: split(sep, 1) is the whole string (a limit counts pieces, as in Kotlin); to split '\
'once write split(sep, 2) [D30]/2' <<'E'
println("a,b".split(",", 1))
E
t diag-d31-view-change 's:2:8: .keys gives a new list, so .remove() would change only that copy, not the map '\
'(in Kotlin it is a view of the map); change the map: m.remove(k) [D31]/2' <<'E'
val m = [a: 1]
m.keys.remove("a")
E
t diag-d32-fun-block 's:1:11: fun f() = sh { … } would give the command'\''s output as text, so a call as a '\
'statement would show nothing: to run the command write fun f() { sh { … } }; for its output write = sh { … '\
'}.text() [D32]/2' <<'E'
fun f() = sh { ls }
E
t diag-d33-declared-null 's:1:8: val n is declared Int, but its value is null; declare it Int? if null is meant '\
'[D33]/2' <<'E'
val n: Int = null
E
t diag-d34-quotient 's:2:25: a quotient as the count or index of take: '\''/'\'' is exact, so this works only when '\
'the division comes out whole (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), '\
'or (a / b).roundToInt() [D34]/2' <<'E'
val xs = [1, 2, 3]
println(xs.take(xs.size / 2))
E
t diag-d35-lambda-alone 's:1:1: a lambda that nobody calls: { … } on its own line is a lambda in dialectsh '\
'script (as in Kotlin), not a block, so its code would never run; for a scope write if (true) { … }, or a '\
'function [D35]/2' <<'E'
{ println(1) }
E
t diag-d36-dropped 's:2:1: the answer of '\''=='\'' is dropped; to assign write =; for a check write assert(…) or if '\
'(…) [D36]/2' <<'E'
val n = 1
n == 2
E
t diag-e14-quote-it 's:1:12: unexpected '\''('\''; quote it [E14]/2' <<'E'
run { echo (x) }
E
t diag-rt-division 's:1: division by zero/1' <<'E'
println(1 div 0)
E
t diag-rt-null-member 's:2: null has no '\''size'\''; use ?.size/1' <<'E'
val m = [a: 1]
println(m.b.size)
E
t diag-rt-index 's:1: index 5 is out of range (size 2)/1' <<'E'
println([1, 2][5])
E
t diag-rt-not-integer 's:1: '\''a'\'' is not an integer/1' <<'E'
println("a".toInt())
E
t diag-rt-command-failed 's:1: false: exit status 1/1' <<'E'
run { false }
E
t diag-rt-not-found 's:1: no_such_command_zz: not found/127' <<'E'
run { no_such_command_zz }
E
t diag-rt-thrown 's:1: boom/1' <<'E'
throw "boom"
E
t diag-rt-tojson 's:1: toJson: a function cannot be JSON/1' <<'E'
println([a: { 1 }].toJson())
E
t diag-rt-for-kind 's:1: a for loop needs a list, map, range, string or a stream of lines (stdin.lines(), run { '\
'… }.stream()), not an integer/1' <<'E'
for (x in 5) println(x)
E

# tx NAME WANT: the script on stdin; WANT is stderr and stdout as they are (file name cut), then /STATUS
tx() {
  tn=$1 tw=$2
  cat > s.dsh
  got=$(DSH_NOTRACE=1 timeout 15 "$D" s.dsh </dev/null 2>&1; echo "/$?")
  got=$(printf %s "$got" | sed "s,[^ ]*s\.dsh:,s:,g")
  if [ "$got" = "$tw" ]; then echo "ok $tn"; else echo "BAD $tn: want '$tw' got '$got'"; bad=1; fi
}
tx diag-excerpt "s:2:9: unknown name 'nope' [D5]
  2 | println(nope)
    |         ^
/2" <<'E'
val a = 1
println(nope)
E
# a tab before the column stays a tab under it, so the caret lines up; a character past ASCII is one column
tx diag-excerpt-tab-utf8 "s:1:16: unknown name 'y' [D5]
  1 | 	val s = \"é\" + y
    | 	              ^
/2" <<'E'
	val s = "é" + y
E
# the text ends early: the caret stands after its last character, on its line
tx diag-excerpt-eof "s:2:11: expected an expression, found the end of the script [D2]
  2 | println(1,
    |           ^
/2" <<'E'
val a = 1
println(1,

E
# a whole-line check points at the first character that is not a blank; line 10 widens the gutter
tx diag-excerpt-line "s:10:3: the answer of '==' is dropped; to assign write =; for a check write assert(…) or if (…) [D36]
  10 |   n == 2
     |   ^
/2" <<'E'
val n = 1








  n == 2
E
# a run-time error has no column and no excerpt
tx diag-runtime-plain "s:2: division by zero
/1" <<'E'
val z = 0
println(1 div z)
E

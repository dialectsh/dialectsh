# SPDX-License-Identifier: MIT

t self-tests "body ok adds BAD fails: s:4: assertion failed: one and one ok commands BAD: 3 tests, 1 failed/1" test <<'E'
fun add(a, b) = a + b
test("adds") { assert(add(1, 2) == 3) }
test("fails") {
  assert(add(1, 1) == 3, "one and one")
}
test("commands") { assert(run { echo hi } == "hi") }
println("body")
E
# exit() in a test ends the run; a failure's message is its text
t test-exit "/3" test <<'E'
test("one") { exit(3) }
test("two") { println("two ran") }
E
t test-messages "BAD a: boom BAD b: [code: 3] BAD c: s:3: false: exit status 1 BAD: 3 tests, 3 failed/1" test <<'E'
test("a") { throw "boom" }
test("b") { throw [code: 3] }
test("c") { run { false } }
E
t tail-line "s:2: index 3 is out of range (size 1)/1" <<'E'
fun f(x) =
  x[3]
println(f([1]))
E

t kinds "s:1:26: a list has no method 'trim' [D22]/2" <<'E'
println(sql { select 1 }.trim())
E
t kinds-string "s:2:14: a string has no method 'size'; its length is .length [D22]/2" <<'E'
println("ok")
println("ab".size())
E
t kinds-ok "[a, b] [1] X true/0" <<'E'
println(run { echo a b }.split(" "), sql { select 1 as a }.map { it.a }, "x".uppercase(), re { a }.matches("a"))
E

t named-block-args "s:1:12: a block takes its arguments in order, not by name [D8]/2" <<'E'
println(jq(opts = 1) { . })
E
t named-sh-special "s:1:4: IFS is a variable sh itself reads; give the value another name, or set it for the block with .env([IFS: …]) [D8]/2" <<'E'
sh(IFS = ",") { echo }
E
t kinds-empty "s:1:20: a list has no method 'trim' [D22]/2" <<'E'
println("ran"); [].trim()
E
t test-once "body ok: 1 tests, 0 failed/0" test:x test <<'E'
test("x") { println("body") }
E

t default-explicit-null "guest anonymous anonymous Ada/0" <<'E'
fun label(name: String? = "guest") = name ?: "anonymous"
println(label(), label(null), label(name = null), label("Ada"))
E
# a default is for an omitted argument only: a given null is passed, for every kind of call, and the default does not run;
# library options still take null as absent; copy() agrees with the constructor; getOrDefault keeps a JSON null (spec/10)
t default-null-forms "d null null null P(x=null, y=1) P(x=null, y=1) P(x=null, y=2) P(x=a, y=2) null 0 1, 2 null null null d"\
" a s:15: property x of Q is declared String, but its value is null; declare it String? if null is meant/0" <<'E'
fun f(x = "d") = x
val g = f
data class P(val x = "d", val y = 1)
val p = P("a", 2)
println(f(), f(null), f(x = null), g(null), P(null), P(x = null), p.copy(x = null), p.copy())
var calls = 0
fun fb() { calls += 1; return "d" }
fun h(x = fb()) = x
data class Q(val x: String = "d")
println(h(null), calls, [1, 2].joinToString(separator = null))
val m = """{"x":null}""".parseJson()
fun k(x) = x
fun fw(y = null) = f(y)
println(f(m.x), f(m.y), k(m.getOrDefault("x", "d")), k(m.getOrDefault("y", "d")), fw("a"))
try { Q("a").copy(x = null) } catch (e) { println(e) }
E
t default-outer "7 P(x=7) 2 3/0" <<'E'
val x = 7
fun f(x = x) = x
data class P(val x = x)
println(f(), P(), f(2), P(3).x)
E
t lambda-block-value "[hi] 2/0" <<'E'
println([1].map { if (true) run { printf hi }.text() }, { sql { select 2 as a }[0].a }())
E
t lambda-run-stmt "1 2/0" <<'E'
[1, 2].forEach { run { echo $it } }
E
t json-key-brace "[}: 1]/0" <<'E'
println(json { ${"}"}: 1 })
E
t range-loop-int "s:2: a range needs two integers, not a rational; '/' is exact: for integer division write a div b"\
" (a.floorDiv(b) rounds down), or round: x.roundToInt()/1" <<'E'
val a = 1.5
for (i in a..2) println(i)
E
t hoist-identity "true 1/0" <<'E'
val saved = f
val x = 1
fun f() = x
println(saved === f, saved())
E
t dup-later "s:2:5: 'f' is already declared in this block [D3]/2" <<'E'
val f = 1
fun f() = 2
E

# blocks in statements and expressions
t block-chain-stmt "f x/0" <<'E'
run { touch x }
run { ls x }.lines().forEach { println("f " + it) }
E
t block-many-expr "s:3:3: one pipeline here; end the line above with \\ or | to continue it [E4]/2" <<'E'
val x = run {
  echo a
  echo b
}
E
# a '.' on the next line continues the block as a receiver, as on its own line: a block of several commands is E4
# there, not Lua that cannot load (found by t/fuzz/frontends.sh)
t block-many-nextline-dot "s:1:5: one pipeline here; several commands work only in a statement [E4]/2" <<'E'
run { true; echo a }
. j = 1
E
t block-nextline-dot "hi/0" <<'E'
run { echo hi }
  .lines().forEach { println(it) }
E
t block-brace-line "s:2:1: the '{' of a block stands on the line of its name [D14]/2" <<'E'
val r = sql(sqlite.memory())
{ select 1 }
E

# the generated Lua keeps lines
lines all <<'E'
val x = [
  1,
  2]
fun f(a,
      b) = a +
  b
val s = """
   a
   b
"""
val m = if (x.size > 1) {
  "many"
} else {
  "few"
}
run {
  echo a
  echo b
}
val r = sql {
  select 1
}
val k = when (r.size) {
  1 -> "one"
  else -> "more"
}
sh {
  echo a
}
val p = re {
  a # b
}
E
t runtime-line "s:4: index 9 is out of range (size 2)/1" <<'E'
val x = [
  1,
  2]
println(x[
  9])
E

# one parse into a tree: hoisting, blocks in a string's ${ }, a statement when as a value, named arguments in source order
t hoist "1 P(x=1, y=2) 2/0" <<'E'
println(f())
println(P(1), g(1))
fun f() = 1
data class P(val x, val y = 2)
fun g(x) = x + 1
E
t hoist-ready "12/0" <<'E'
val base = 10
println(g(1))
fun g(x) = h(x) + 1
fun h(x) = x + base
E
t hoist-through "s:1: 'g' is called before line 2 has run: it uses 'base', which gets its value there/1" <<'E'
println(g(1))
val base = 10
fun g(x) = h(x)
fun h(x) = x + base
E
t hoist-later "2 2/0" <<'E'
task("default") { println(f()) }
val k = f
val x = 2
fun f() = x
println(k())
E
t hoist-line "s:4: index 3 is out of range (size 1)/1" <<'E'
println(f())
fun f() {
  val a = [1]
  return a[3]
}
E
t hoist-later-val-nested "s:3:11: unknown name 'y' [D5]/2" <<'E'
fun f() = 1
if (true) { val y = 1 }
fun g() = y
E
t hoist-twice "s:2:5: 'f' is already declared in this block [D3]/2" <<'E'
fun f() = 1
fun f() = 2
E
t string-blocks 'a\d+b [a: 1] <hi> x[k: [1, 2]] 3/0' <<'E'
println("a${ re { \d+ } }b", "${ sql { select 1 as a }[0] }", "<${ run { echo hi } }>", """x${ json { "k": [1, ${ 1 + 1 }] } }""", "${ "${ [1, 2, 3].size }" }")
E
t string-block-line "s:2: index 4 is out of range (size 1)/1" <<'E'
val s = "a${
  sql { select 1 }[4] }"
E
t when-value "[a, b] [small, big] [null, 30] 2/0" <<'E'
println([1, 2].map { x -> when (x) { 1 -> "a"; else -> "b" } }, [1, 2].map { if (it > 1) "big" else "small" }, [1, 3].map { when { it > 2 -> { val q = it; q * 10 } } })
val v = if (true) {
  when (1) {
    1 -> 2
    else -> 3
  }
} else 4
println(v)
E
t named-order "BAAB(C) 12z/0" <<'E'
fun f(a, b, c = "(C)") = "$a$b$c"
fun p(x) { print(x); return x }
println(f(b = p("B"), a = p("A")))
println(f(c = "z", a = 1, b = 2))
E
lines tree <<'E'
println(f(b = 2,
  a = 1))
val s = "${ sql {
  select 1 } }"
fun f(a, b) = a + b
data class P(val x)
E

# a value is never lost quietly
t lost-values "[null] 1 2 a null x [null] 1 [3] 2/0" <<'E'
val g = { val a = 1 }
println([g()], [g()].size, [1, g()].size)
println("a", g())
val l = [3]
println([l.forEach { }], [println("x")].size)
println(l, [1, g(), g()].size - 1)
E
t no-value-fun "s:4:10: 'f' gives no value (its { } body has no return with a value); call it as a statement [D24]/2" <<'E'
fun f() { val a = 1 }
f()
[1].forEach { f() }
println([f()])
E
t no-value-ends-in-exit "no/3" <<'E'
fun die(m) { println(m); exit(3) }
val x = null ?: die("no")
E
t some-return "1 null/0" <<'E'
fun g(n) { if (n > 0) return n }
println(g(1), g(0))
E
t lost-last-line "s:2:3: the value of this line is lost: a function with { } gives a value only by return; write 'return …',"\
" or 'fun add(…) = …' [D23]/2" <<'E'
fun add(a, b) {
  a + b
}
E
t run-in-value-if "yes v=yes w=t 2/0" <<'E'
val c = true
val v = if (c) run { echo yes } else run { echo no }
println(v)
println("v=" + v)
val w = when (c) { true -> run { echo t }; else -> run { echo f } }
println("w=" + w)
fun h(c) = if (c) run { echo 1 } else run { echo 2 }
println(h(false))
E
t run-in-nested-value-if "nested/0" <<'E'
val c = true
val z = if (c) { if (c) run { echo nested } else "1" } else "2"
println(z)
E
t value-if-decl "s:1:1: a branch of an if used as a value ends in a declaration; its value would be null [D25]/2" <<'E'
val x = if (true) { val a = 1 } else 2
E
t value-if-empty "s:1:1: an empty branch of an if used as a value; its value would be null [D25]/2" <<'E'
val x = if (true) { } else 2
E
t value-when-assign "s:1:1: a branch of a when used as a value ends in an assignment; its value would be null [D25]/2" <<'E'
val x = when (1) { 1 -> { var q = 0; q += 1 }; else -> 2 }
E
t value-if-no-else "s:1:1: an if without else ends a branch of an if used as a value; when no branch runs its value would be null [D25]/2" <<'E'
val y = if (true) { if (false) 1 } else 2
E
t lambda-if-no-else "3 [null, big]/0" <<'E'
val y = if (true) { if (false) 1 else 3 } else 2
println(y, [1, 2].map { if (it > 1) "big" })
E
t start-no-args "s:1:21: '.start()' takes no arguments, not 1 [E22]/2" <<'E'
val j = run { true }.start(1)
E

# messages speak dsh: no Lua or Lua-shell words
t msg-null "s:2: argument 1 of echo is null; for 'maybe nothing' write \${x?}/1" <<'E'
val x = null
run { echo $x }
E
t msg-empty "s:2: argument 2 of echo is an empty list; for 'maybe nothing' write \${x?}/1" <<'E'
val l = []
run { echo a $l }
E
t msg-map "s:2: a map is not a command argument; give a string or a list/1" <<'E'
val m = [a: 1]
run { echo $m }
E
t msg-hole "s:2: element 1 of a list for a command is null/1" <<'E'
val l = [1, null, 3]
run { echo $l }
E
t msg-dash "s:2: argument 1 of echo starts with '-' (a value is never an option): echo would take it as one, and prints a"\
" '--' too; write printf -- '%s\\n' \$x, or \${x!} to pass it as it is/1" <<'E'
val x = "-n"
run { echo "${x}b" }
E
t msg-path "s:2: argument 1 of cat has an empty path component; for 'maybe empty' write \${x?}/1" <<'E'
val x = ""
run { cat a/${x}/b }
E
t msg-input 's:1: element 0 of the input holds a line break; give one string: .input(l.joinToString("\n"))/1' <<'E'
run { cat }.input(["a\nb"]).run()
E
t msg-input-map "s:1: the input is a map, not a list/1" <<'E'
run { cat }.input([a: 1]).run()
E
t msg-env "s:1: .env: 1 is not a variable name/1" <<'E'
run { true }.env([1: 2]).run()
E
t msg-allow "s:1: .allow(n) needs a command name in a pipeline: .allow([grep: 1])/1" <<'E'
run { true | true }.allow(1).run()
E
t msg-timeout "s:1: .timeout needs seconds (a number above 0)/1" <<'E'
run { true }.timeout(-1).run()
E
t msg-sleep "s:1: sleep needs seconds (a number, 0 or more)/1" <<'E'
sleep(-1)
E
t msg-call-null "s:3: 'f' is null, not a function/1" <<'E'
val f = 1
if (true) { val f = null
f() }
E
t msg-call-num "s:2: 'g' is a number, not a function/1" <<'E'
var g = 5
fun h() { g() }
h()
E
for obj in http math Table SecureRandom; do
  t "msg-call-$obj" "s:2: '$obj' is a $obj, not a function/1" <<E

$obj()
E
done
t msg-stack "s:1: too many nested calls (stack overflow); does a function call itself without end?/1" <<'E'
fun f(n) = f(n + 1)
f(1)
E
t msg-stack-caught "s:1: too many nested calls (stack overflow); does a function call itself without end?/0" <<'E'
fun f(n) = f(n + 1)
try { f(1) } catch (e) { println(e) }
E
# the same scripts and more, trusted and untrusted: none of these words may show
words() { : > words.out; rm -rf w && mkdir w && awk -v RS=@ 'NF { f = sprintf("w/%03d.dsh", ++n); sub(/^\n/, ""); printf "%s\n", $0 > f; close(f) }'
  for f in w/*.dsh; do for u in "" 2; do DSH_UNTRUSTED=$u timeout 15 "$D" "$f" </dev/null >> words.out 2>&1; done; done
  [ "$(ls w | wc -l)" -ge 26 ] && [ "$(grep -c . words.out)" -ge 52 ] || { echo "BAD msg-words: too few scripts ran"; bad=1; return; }
  if grep -n -E "nil|sh\.[a-z]|local '|upvalue '|global '|field '|\.lua:|table|attempt to|:(input|env|allow|timeout|start)" words.out; then
  echo "BAD msg-words"; bad=1
else
  echo "ok msg-words"
fi
}
words <<'E'
http("x")@
math("x")@
Table()@
SecureRandom()@
val x = null
run { echo $x }@
val l = []
run { echo $l }@
val m = [a: 1]
run { echo $m }@
val l = [1, null]
run { echo $l }@
val x = "-n"
run { echo $x }@
val x = ""
run { cat a/${x}/b }@
run { cat }.input(["a\nb"]).run()@
run { cat }.input([[1]]).run()@
run { cat }.input([a: 1]).run()@
run { cat }.input(null).run()@
run { true }.env([1: 2]).run()@
run { true }.env(3).run()@
run { true }.env([A: [1]]).run()@
run { true }.allow("x").run()@
run { true | true }.allow(1).run()@
run { true }.allow([zz: 1]).run()@
run { true }.allow([1, 2]).run()@
run { true }.timeout(-1).run()@
run { true }.cwd(null).run()@
sleep(-1)@
glob(null)@
env.B = [1]@
val f = null
f()@
val g = 5
g()@
fun f(n) = f(n + 1)
f(1)@
fun f(n) = f(n + 1)
try { f(1) } catch (e) { println(e) }@
E

# ${x?}: maybe nothing
t maybe "a b|a b|a p q b|<>|ab/0" <<'E'
val x = null
val l = []
val pq = ["p", "q"]
val e = ""
print(run { echo a ${x?} b } + "|")
print(run { echo a ${l?} b } + "|")
print(run { echo a ${pq?} b } + "|")
print(run { echo "<${e?}>" } + "|")
println(run { echo "a${x?}b" })
E
t maybe-path "ok/0" <<'E'
val x = ""
run { mkdir -p a/b }
run { test -d a/${x?}/b }
println("ok")
E
t maybe-dash "s:2: argument 1 of echo starts with '-' (a value is never an option): echo would take it as one, and prints a"\
" '--' too; write printf -- '%s\\n' \$x, or \${x!} to pass it as it is/1" <<'E'
val x = "-n"
run { echo ${x?} }
E
t maybe-bare "s:2:12: unclear: write \${x?} for 'maybe nothing', or \"\$x\"? for a pattern [E17]/2" <<'E'
val x = "a"
run { echo $x? }
E
t maybe-string-only-run "s:2:13: \${x?} (nothing when x is null or empty) works in a command, run { … }; in a string write \${x ?: \"\"} [D2]/2" <<'E'
val x = null
println("${x?}")
E
t msg-trailing-null "s:2: element 1 of a list for a command is null/1" <<'E'
val l = ["a", null]
run { cat }.input(l).run()
E
t msg-nested "s:1: element 0 of a list for a command is a list; give strings/1" <<'E'
run { printf "[%s]" ${[["a"], "b"]} }
E
t msg-call-list "s:2: 't' is a list, not a function/1" <<'E'
var t = [1]
fun h() { t() }
h()
E
t maybe-redirect "s:2:17: \${x?} is for arguments; a redirect target is one file name [E12]/2" <<'E'
val x = "o.txt"
run { echo hi > ${x?} }
E
t maybe-assign "s:2:9: \${x?} is for arguments; an assignment always has a value [E13]/2" <<'E'
val x = "v"
run { A=${x?} true }
E
# a thrown string is the script's own text, trusted and untrusted: never read as a Lua error
for u in "" 2; do printf 'throw "stack overflow"\n' > th.dsh; got=$(DSH_UNTRUSTED=$u timeout 15 "$D" th.dsh </dev/null 2>&1 | sed 's,[^ ]*th\.dsh:,th:,')
  if [ "$got" = "th:1: stack overflow" ]; then echo "ok msg-thrown-kept$u"; else echo "BAD msg-thrown-kept$u: got '$got'"; bad=1; fi; done

# arity of declared funs and data classes
t arity-few "s:2:10: no argument for 'b': fun f(a, b) [D8]/2" <<'E'
fun f(a, b) = a
println(f(1))
E
t arity-many "s:2:10: too many arguments: fun f(a) takes 1, not 2 [D8]/2" <<'E'
fun f(a) = a
println(f(1, 2))
E
t arity-data "s:2:10: no argument for 'a': data class P(a, b = …) [D8]/2" <<'E'
data class P(val a, val b = 0)
println(P())
E
t arity-hoisted "s:1:10: too many arguments: fun g(n) takes 1, not 2 [D8]/2" <<'E'
println(g(1, 2))
fun g(n) = n
E
t arity-trail "s:2:11: no argument for 'a': fun g(a, h); a trailing lambda gives the last parameter [D8]/2" <<'E'
fun g(a, h) = h(a)
println(g { it + 1 })
E
t arity-ok "11 3 30 P(a=1, b=0)/0" <<'E'
fun f(a, b = 1) = a + b
data class P(val a, val b = 0)
fun g(a, b = 2, h) = h(a + b)
println(f(1) + f(1, 5) + f(b = 2, a = 1), g(0) { it + 1 }, g(1) { x -> x * 10 }, P(1))
E
t arity-value-unchecked "null/0" <<'E'
fun f(a, b) = b
val g = f
println(g(1))
E

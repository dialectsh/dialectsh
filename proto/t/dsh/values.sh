#!/bin/sh
# SPDX-License-Identifier: MIT
# the values of spec/16 (Bytes, Sequence, error records), at level 2 and again at level 3: t/dsh/values.sh [dsh]. MIT
H=$(realpath "$(dirname "$0")/../.."); D=${1:-$H/build/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; T=$(mktemp -d); bad=0
cd "$T" || exit 1
embedded=$("$D" --dialect lua -c 'io.write(tostring(vp.libembedded()))') || exit 1
# t NAME WANT: the script on stdin runs at each level; WANT is output (both streams, file name cut, lines joined)/status
# SIGPIPE ignored when this script started (a container started so, `trap '' PIPE` above): commands inherit that, as
# from bash, so a write to a closed pipe is an error, not a death by SIGPIPE; the checks that want the death skip
pipeign=false; v=$(sed -n 's/^SigIgn:[[:space:]]*//p' /proc/$$/status 2>/dev/null); v=${v#????????????}; [ -n "$v" ] && [ $(( 0x$v & 0x1000 )) -ne 0 ] && pipeign=true
t() { tn=$1 tw=$2; shift 2; cat > s.dsh
  case $embedded:$tn in true:seq-owned-*) echo "skip $tn (DSH_OWNED is a development diagnostic)"; return;; esac
  case $pipeign:$tn in true:ok-upstream-signal) echo "skip $tn (SIGPIPE ignored on entry)"; return;; esac
  for lv in 2 3; do if [ $lv = 3 ]; then F=--untrusted=3; else F=--untrusted; fi
    got=$(timeout 15 "$D" $F s.dsh "$@" </dev/null 2>&1; echo "/$?"); got=$(printf %s "$got" | sed -e '/^  [ 0-9]* | /d' -e "s,[^ ]*s\.dsh:,s:,g" | tr '\n\t' '  ' | sed 's, */\([0-9]*\) *$,/\1,')
    if [ "$got" = "$tw" ]; then echo "ok $tn/$lv"; else echo "BAD $tn/$lv: want '$tw' got '$got'"; bad=1; fi; done; }

# Bytes (L2)
t bytes-make "Bytes(size=6) 6 104 195 68c3a96c6c6f aMOpbGxv héllo/0" <<'E'
val b = "héllo".toBytes()
println(b, b.size, b[0], b[1], b.toHex(), b.toBase64(), b.toText())
E
t bytes-ops "[0, 255, 16] true false 9 c3a9 3 true -1/0" <<'E'
val b = "héllo".toBytes()
val c = "00ff10".fromHex()
println(c.toList(), c == Bytes.of(0, 255, 16), c == Bytes.of(0), (b + c).size, b.slice(1..2).toHex(), b.indexOf("l".toBytes()), b.startsWith("h".toBytes()), b.indexOf("z".toBytes()))
E
t bytes-magic "true true false Bytes Bytes(size=0)/0" <<'E'
println(Bytes.of(0x28, 0xb5, 0x2f, 0xfd).isZstd(), Bytes.of(0x1f, 0x8b, 8).isGzip(), Bytes.of(1).isGzip(), Bytes, "".toBytes())
E
t bytes-base64-pad "YQ== YWI= YWJj/0" <<'E'
println("a".toBytes().toBase64(), "ab".toBytes().toBase64(), "abc".toBytes().toBase64())
E
t bytes-in-list "true 2/0" <<'E'
val l = ["a".toBytes(), "b".toBytes()]
println(l.contains("b".toBytes()), l.size)
E
t bytes-cmd-word "s:2: Bytes is not a command argument; write b.toText() for its text, or give it to the command's input: run { … }.input(b)/1" <<'E'
val b = "x".toBytes()
run { echo $b }
E
t bytes-json "s:1: toJson: a Bytes cannot be JSON; write b.toBase64() for its text/1" <<'E'
println(["x".toBytes()].toJson())
E
t bytes-map-key "s:2: a map key is a string, number or Boolean, not a Bytes/1" <<'E'
val m = [:]
m["x".toBytes()] = 1
E
t bytes-input "abc/0" <<'E'
println(run { cat }.input("abc".toBytes()).text())
E
t bytes-hex-bad "s:1: fromHex: 'g' at offset 1 is not a hex digit/1" <<'E'
println("0g".fromHex())
E
t bytes-hex-odd "s:1: fromHex: an odd number of hex digits (3)/1" <<'E'
println("abc".fromHex())
E
t bytes-of-bad "s:1: Bytes.of takes integers from 0 to 255, not 256/1" <<'E'
println(Bytes.of(1, 256))
E
t bytes-index-bad "s:1: index 3 is out of range (size 3)/1" <<'E'
println("abc".toBytes()[3])
E
t bytes-plus-string "s:1: '+' joins Bytes with Bytes, not a string; write s.toBytes(), or b.toText() + s for text/1" <<'E'
println("a".toBytes() + "b")
E

# Sequence (L3): lazy, single pass
t seq-lazy "0 [20, 30] 3/0" <<'E'
var n = 0
val s = [1, 2, 3, 4, 5].asSequence().map { n += 1; it * 10 }.filter { it > 10 }
println(n)
println(s.take(2).toList(), n)
E
t seq-twice "[1, 2] s:3: a Sequence is read once, and this one was read already (by toList); keep its elements with toList() to read them again/1" <<'E'
val s = [1, 2].asSequence()
println(s.toList())
println(s.toList())
E
t seq-for "1 2 3/0" <<'E'
for (x in (1..10).asSequence()) { if (x > 3) break; println(x) }
E
t seq-ops "2 <3+1+2 [[1, 2, 3], [4, 5, 6], [7]] 6 2 true false [3, 4] [1, 2] null Sequence/0" <<'E'
println((1..1000000000).asSequence().map { it * 2 }.first(), [3, 1, 2].asSequence().joinToString(separator = "+", prefix = "<"))
println((1..7).asSequence().chunked(3).toList(), [1, 2, 3].asSequence().sumOf { it }, [1, 2, 3].asSequence().count { it > 1 }, [1, 2].asSequence().any { it > 1 }, [1, 2].asSequence().none(), (1..5).asSequence().dropWhile { it < 3 }.takeWhile { it < 5 }.toList())
println([1, null, 2].asSequence().mapNotNull { it }.toList(), [1, 2].asSequence().firstOrNull { it > 5 }, [1, 2].asSequence())
E
# owned sources: an early for exit and a terminal operation close theirs; a dropped val's is closed at the end
export DSH_OWNED=1
t seq-owned-closed "1 2 3 dialectsh: owned objects open at the end: 0/0" <<'E'
for (x in (1..10).asSequence()) { if (x > 1) break; println(x) }
println([2, 3].asSequence().map { it }.first(), [3].asSequence().toList()[0])
E
# a list or range source is memory only: not owned; the count is still told on every way out
t seq-owned-dropped "dialectsh: owned objects open at the end: 0/0" <<'E'
val s = [1, 2].asSequence().map { it }
val q = (1..5).asSequence()
E
t seq-owned-exit "dialectsh: owned objects open at the end: 0/3" <<'E'
val s = [1].asSequence()
exit(3)
E
t seq-owned-error "s:2: boom dialectsh: owned objects open at the end: 0/1" <<'E'
val s = [1].asSequence()
throw "boom"
E
t seq-owned-after-task "[1] dialectsh: owned objects open at the end: 0/0" a <<'E'
task("a") { println([1].asSequence().toList()) }
E
unset DSH_OWNED
t seq-many-unread "200000/0" <<'E'
var n = 0
for (i in 1..200000) { val s = [i, i, i, i, i, i, i, i].asSequence().map { it }; n += 1 }
println(n)
E
t seq-list-shrinks "[3, 4] 1 s:6: the list changed while a Sequence over it was read (an element added or removed), so an element would be skipped or seen twice; read a copy: l.toList().asSequence()/1" <<'E'
val l = [1, 2, 3]
val s = l.asSequence()
l.add(4); l.removeAt(0); l.removeAt(0)
println(s.toList())
val l2 = [1, 2, 3]
for (x in l2.asSequence()) { if (x == 1) l2.removeAt(2); println(x) }
E
t seq-bad-arg-keeps "bad [1, 2, 3]/0" <<'E'
val s = [1, 2, 3].asSequence()
try { s.map(5) } catch (e) { println("bad") }
println(s.toList())
E
t seq-per-element "4 1, 3/0" <<'E'
var n = 0
println([1, 2].asSequence().onEach { n += it }.sumOf { n })
var k = 0
println([1, 2].asSequence().onEach { k += it }.joinToString { "$k" })
E
t seq-optional-fn "s:1: first needs a function { … }/1" <<'E'
println([1].asSequence().first(5))
E
t seq-second-use-name "1 s:3: a Sequence is read once, and this one was read already (by sumOf); keep its elements with toList() to read them again/1" <<'E'
val s = [1].asSequence()
println(s.sumOf { it })
s.toList()
E
t seq-list-way "s:1: a Sequence has no method 'sorted'; it needs every element at once: s.toList().sorted(…) (toList() reads the whole Sequence into memory)/1" <<'E'
val x = [1].asSequence().sorted()
E
t seq-destructuring-for "3/0" <<'E'
for ((a, b) in [[1, 2], [3, 4]].asSequence()) { println(a + b); break }
E
t is-bytes-sequence "true true false false/0" <<'E'
println("a".toBytes() is Bytes, [1].asSequence() is Sequence, 1 is Bytes, [1] is Sequence)
E
t bytes-slice-steps "ace fed 0/0" <<'E'
val b = "abcdef".toBytes()
println(b.slice(0..5 step 2).toText(), b.slice(5 downTo 3).toText(), b.slice(3 until 3).size)
E
t seq-first-empty "s:1: first: the Sequence is empty; firstOrNull() gives null/1" <<'E'
println([].asSequence().first())
E
t seq-cmd-word "s:2: a Sequence is not a command argument; write s.toList()/1" <<'E'
val s = [1].asSequence()
run { echo $s }
E

# error records: parseJson and parseCsv raise ParseFailure
t parse-json-caught "parse json 1 true true/0" <<'E'
try { "{".parseJson() } catch (e: ParseFailure) { println(e.kind, e.format, e.line, e is Error, e.message.startsWith("parseJson: line 1")) }
E
t parse-csv-caught "parse csv true/0" <<'E'
try { "a,b\n1".parseCsv() } catch (e) { println(e.kind, e.format, e is ParseFailure) }
E
t parse-uncaught "s:1: parseJson: line 1, column 4: unexpected end/1" <<'E'
"[1,".parseJson()
E
t parse-not-command "ok/0" <<'E'
try { run { false } } catch (e: ParseFailure) { println("wrong") } catch (e: CommandFailure) { println("ok") }
E

# the L5 names are built now (WP4): withTimeout is a function and returns its body's value
t built-withTimeout "1/0" <<'E'
println(withTimeout(1) { 1 })
E

# Option values and pipeline failures at both trust levels.
# after an option, a value that looks like an option itself (-k2,2) needs ${x!}; text and numbers pass
t dash-after-option "-m|-5 degrees|-m|-k2,2|-n|-5| s:6: argument 2 of sort starts with '-' and looks like an option, after -r: if it is -r's value write \${x!} (it may start with '-'), or join them: -r=\$x or -r\$x/1" <<'E'
val key = "-k2,2"
val m = "-5 degrees"
val n = "-5"
run { printf "%s|" -m $m -m ${key!} -n $n }
println()
run { sort -r $key }
E
# ${x!} at level 3 too, a list as well
t opts-pass "-n|x|-v|/0" <<'E'
val a = ["-n", "x"]
val v = "-v"
run { printf "%s|" ${a!} ${v!} }
E
# a signal in an earlier stage raises, even when the last stage failed with a status; an upstream SIGPIPE does not
t ok-upstream-signal "raised: sh: killed by signal 15 raised: sh: killed by signal 15 y false true/0" <<'E'
try { println(run { /bin/sh -c 'kill -TERM $$' | false }.ok()) } catch (e) { println("raised:", e.message) }
try { println(run { /bin/sh -c 'kill -TERM $$' | false }.status()) } catch (e) { println("raised:", e.message) }
println(run { yes | head -c 2 | grep -q x }.ok(), run { yes | head -c 2 }.ok())
E
# x ?: return takes the null first, then the type is checked, in a val and in an assignment
t elvis-type-order "n 3 val n is declared Int, but its value is a string 0 5 var m is declared Int, but its value is a string 5/0" <<'E'
fun f(x) { val n: Int = x ?: return; println("n", n) }
f(null)
f(3)
try { f("s") } catch (e) { println(e.message) }
var m: Int = 0
fun g(x) { m = x ?: return }
g(null)
println(m)
g(5)
println(m)
try { g("bad") } catch (e) { println(e.message) }
println(m)
E
# a data class keeps its property types: a var's assignment and copy() check them
t data-prop-types "property n of P is declared Int, but its value is a string property n of P is declared Int, but its value is a string P(n=2, s=t, any=x) property s of P is declared String?, but its value is an integer (3)/0" <<'E'
data class P(var n: Int, val s: String? = null, var any = 1)
val p = P(1)
try { p.n = "bad" } catch (e) { println(e.message) }
try { println(p.copy(n = "bad")) } catch (e) { println(e.message) }
p.n = 2
p.any = "x"
println(p.copy(s = "t"))
try { println(p.copy(s = 3)) } catch (e) { println(e.message) }
E
# a decimal that needs a boxed rational is a REAL parameter, as a short one is
t sql-long-decimal "[[n: 0.12345678901234568]]/0" <<'E'
val x = 0.123456789012345678
println(sql { select $x as n })
E
# Unit is no value: a body without a value is fine, a value is refused (at compile time for a literal)
t unit-return "hello h the value of g is declared Unit, but its value is an integer (42) null/0" <<'E'
fun f(): Unit { println("hello") }
f()
fun h(): Unit { println("h"); return }
h()
fun g(x): Unit = x
try { println(g(42)) } catch (e) { println(e.message) }
println(g(null))
E
t unit-literal "s:1:17: the value of g is declared Unit, which is no value, but it gives an integer; drop ': Unit' to give a value [D33]/2" <<'E'
fun g(): Unit = 42
E
# json { } objects are data maps, nested and long ones too, and jq's results keep it across level 3
t json-block-data "size size size 52 size/0" <<'E'
fun w(f: () -> Any) { try { println(f()) } catch (e) { println(e.message.substringAfter("'").substringBefore("'")) } }
w { json { "x": 1 }.size }
val j = json { "a": { "b": 2 }, "l": [{}] }
w { j["a"].size }
w { j["l"][0].size }
val big = json { "k0": 0, "k1": 1, "k2": 2, "k3": 3, "k4": 4, "k5": 5, "k6": 6, "k7": 7, "k8": 8, "k9": 9, "k10": 10, "k11": 11, "k12": 12, "k13": 13, "k14": 14, "k15": 15, "k16": 16, "k17": 17, "k18": 18, "k19": 19, "k20": 20, "k21": 21, "k22": 22, "k23": 23, "k24": 24, "k25": 25, "k26": 26, "k27": 27, "k28": 28, "k29": 29, "k30": 30, "k31": 31, "k32": 32, "k33": 33, "k34": 34, "k35": 35, "k36": 36, "k37": 37, "k38": 38, "k39": 39, "k40": 40, "k41": 41, "k42": 42, "k43": 43, "k44": 44, "k45": 45, "k46": 46, "k47": 47, "k48": 48, "k49": 49, "k50": 50, "k51": 51 }
w { big.count() }
w { jq(json { "a": { "b": 1 } }) { .a }[0].size }
E
# $n in awk is awk's variable n, so the script's n is refused there as anywhere in the program
t awk-field-var "s:2:24: n in awk { } is awk's own variable (empty unless the program sets it), not the script's n; give it to awk: awk(n = n) { … } [A2]/2" <<'E'
val n = 2
println(awk { { print $n } }.input("a b\n").text())
E
t awk-field-ok "b b/0" <<'E'
println(awk { { print $NF } }.input("a b\n").text(), awk([n: 2]) { { print $n } }.input("a b\n").text())
E
# a '|' inside a quoted jq key does not end the pattern
t jq-pipe-key "[7] [8]/0" <<'E'
val n = 2
println(jq(["a|b": 7]) { . as {"a|b": $n} | $n }, jq(["a\"|b": 8]) { . as {"a\"|b": $m} | $m })
E
# /*/… is a glob; a comment has a blank before its */
t glob-root "true/0" <<'E'
println(run { printf '%s\n' /*/*/bin }.lines().all { it.startsWith("/") })
E
t block-comment "s:1:14: a comment needs its own line in a command block; here /* and the words after it would be arguments of the command; for the text quote it: '/*' [E7]/2" <<'E'
run { echo a /* note */ }
E

# joinToString and zip check their arguments before they take the Sequence; sums are exact over
# the whole Sequence (no parts of 1024), and with a Double they add in order
t seq-join-bad-arg-keeps "joinToString takes a separator, a prefix and a postfix (and a function { }) [1]/0" <<'E'
val s = [1].asSequence()
try { s.joinToString(1, 2, 3, 4) } catch (e) { println(e.message) }
println(s.toList())
E
t seq-zip-used-receiver-keeps-arg "[2]/0" <<'E'
val s = [1].asSequence()
s.toList()
val t = [2].asSequence()
try { s.zip(t) } catch (e) { }
println(t.toList())
E
t seq-sum-wide "2305843009213693952 2305843009213693952 1000/0" <<'E'
println((0..1024).asSequence().sumOf { if (it < 2) 2305843009213693952 else if (it == 1024) -2305843009213693952 else 0 })
println((0..1024).asSequence().map { if (it < 2) 2305843009213693952 else if (it == 1024) -2305843009213693952 else 0 }.sum())
println((1..3000).asSequence().sumOf { 1/3 })
E
t seq-sum-double-order "1.0 1.0 3.5/0" <<'E'
println((0..1025).asSequence().sumOf { when (it) { 0 -> 10000000000000000.toDouble(); 1024 -> -10000000000000000.toDouble(); 1025 -> 1; else -> 0 } })
println((0..1025).map { when (it) { 0 -> 10000000000000000.toDouble(); 1024 -> -10000000000000000.toDouble(); 1025 -> 1; else -> 0 } }.sum())
println([1, 2.5].asSequence().sum())
E

# a stored lambda that ends in a command (spec/10, transparent grouping; todo N5; run.sh group-* has the inline cases)
GW="write run { … }.ok() for a test, .text() for the output, .status() for the exit status"
GR="uses the lambda's value, but the lambda ends in run { }, which runs the command and gives null; $GW"
# a method that uses its value refuses it before the first call,
# also for an empty list, a Sequence and a declared type; forEach, a direct call and () -> Unit run it
t group-stored "map $GR | map $GR | filter $GR | map $GR | map $GR |\
 val k is declared () -> String, but the lambda ends in run { }, which runs the command and gives null;\
 write run { … }.text() for the output, .ok() for a test, .status() for the exit status | hi hi hi hi [ok]/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message, "|") } }
val f = { run { echo hi } }
t { println([1].map(f)) }
t { println([].map(f)) }
val g = { run { true } }
t { println([1].filter(g)) }
val h = { if (it > 0) run { echo hi } else "x" }
t { println([1].map(h)) }
t { println([1].asSequence().map(f).toList()) }
t { val k: () -> String = { run { echo hi } } }
[1].forEach(f)
f()
val u: () -> Unit = f
u()
println([1].map { f()
  "ok" })
E

# a default is for an omitted argument only (spec/10, Q11 a): a given null is passed, by position, by name, through a
# value and to a constructor; leaving a parameter out (trailing, or skipped by name) still takes its default
t default-given-null "null 30 1 2 3 1 nb 3 1 nb 9 1 2 9 1 nb 9 1 nb 3 1 2 3 1 nb 3 P(x=null, y=1) P(x=d, y=1) 0/0" <<'E'
fun t(t: Int? = 30) = t
fun f(a, b = 2, c = 3) = "$a ${b ?: "nb"} $c"
val g = f
fun k(cb) = cb(1, null)
data class P(val x = "d", val y = 1)
var calls = 0
fun fb() { calls += 1; return "d" }
fun h(x = fb()) = x
h(null)
println(t(null), t(), f(1), f(1, null), f(1, null, 9), f(1, c = 9), f(c = 9, a = 1, b = null), g(1, null), g(1), k(f), P(null), P(), calls)
E
t default-typed-null-load "s:2:10: parameter t of f is declared Int, but its value is null; declare it Int? if null is meant, or omit the argument for the default [D33]/2" <<'E'
fun f(t: Int = 30) = t
println(f(null))
E
t default-typed-null-run "30 parameter t of f is declared Int, but its value is null; declare it Int? if null is meant, or omit the argument for the default/0" <<'E'
fun f(t: Int = 30) = t
val y = [null][0]
println(f())
try { f(y) } catch (e) { println(e.message) }
E
# library methods that call a fun with defaults follow the rule too: a null they pass is given, a missing one is not
t default-library-null "[null, 1] [null] [a=n, b=2] null d 1 true/0" <<'E'
fun f(x = "d") = x
fun kv(k, v = "d") = "$k=${v ?: "n"}"
fun fo(acc, x, z = 1) = acc + (x ?: 0) + z
val g: (String?) -> String? = f
println([null, 1].map(f), [null].filter { f(it) == null }, [a: null, b: 2].map(kv), g(null), g(), [null].fold(0, fo), f === f)
E
# an untyped forwarder passes its null on: the default of the function it calls no longer applies (y ?: default does)
t default-forwarder "null d a d/0" <<'E'
fun f(x = "d") = x
fun fw(y = null) = f(y)
fun fw2(y = null) = f(y ?: "d")
println(fw(), fw2(), fw("a"), f())
E

# a fun whose first parameter has a default, used as a value: a given null is passed (the defaulted positions are
# known when the fun is declared, not from the length of its required ones)
t default-value-first "null null 42 P(a=null, b=1, c=2, d=3) P(a=42, b=null, c=null, d=null)/0" <<'E'
fun f(a = 42, b, c, d) = a
val g = f
println(f(null, 1, 2, 3), g(null, 1, 2, 3), g())
data class P(val a = 42, val b, val c, val d)
val mk = P
println(mk(null, 1, 2, 3), mk())
E
DT="but its value is null; declare it"
t default-value-typed "s:1: parameter a of f is declared Int, $DT Int? if null is meant, or omit the argument for the default\
   at f s:1)   at s:3/1" <<'E'
fun f(a: Int = 42, b, c, d) = a
val g = f
println(g(null, 1, 2, 3))
E
# a literal null for a non-null parameter is D33 also in parentheses and for a function type; (() -> R)? takes it
t default-null-d33 "s:3:10: parameter cb of f is declared Function<Int>, $DT Function<Int>? if null is meant, or omit the argument\
 for the default [D33]/2" <<'E'
println("before")
fun f(cb: () -> Int = { 1 }) = cb()
println(f(null))
E
t default-null-paren "s:3:10: parameter x of g is declared Int, $DT Int? if null is meant, or omit the argument for the default [D33]/2" <<'E'
println("before")
fun g(x: Int = 1) = x
println(g((null)))
E
t default-null-fnq "null/0" <<'E'
fun f(cb: (() -> Int)? = { 1 }) = cb
println(f(null))
E
# transparent grouping: (if …), (when …) and (try …) on their own are the statement, so their commands run; at the
# end of a lambda whose value is used they are D29, as without the parentheses
t group-compound-stmt "hi mid t w/0" <<'E'
(if (true) run { echo hi } else run { echo no })
(if (false) run { echo hi } else if (true) run { echo mid } else run { echo no })
(try { run { echo t } } catch (e) { })
val c = 1
(when (c) { 1 -> run { echo w }; else -> run { echo no } })
E
GV="this lambda's value is used, but it ends in run { }, which runs the command and gives null;"
GW="write run { … }.ok() for a test, .text() for the output, .status() for the exit status"
t group-compound-lambda "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([1].map { (if (true) run { echo hit } else "oops") })
E
t group-try-lambda "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([1].map { (try { run { echo hit } } catch (e) { run { echo err } }) })
E
# a let as a statement drops its value, in parentheses too; fold's first argument is its seed, not the reducer
t group-let-stmt "hit 1/0" <<'E'
(1.let { run { echo hit } })
println([1].fold({ run { echo no } }) { a, b -> b })
E
# a command block as a condition is D29 before the script runs: in parentheses, in an if used as a value, in a when
GC="a condition needs a Boolean, and run { … } gives the command's output as text: to test whether the command succeeds"
t group-cond "s:2:6: $GC write run { … }.ok() [D29]/2" <<'E'
println("before")
if ((run { echo hi })) println("yes")
E
t group-cond-value "s:2:13: $GC write run { … }.ok() [D29]/2" <<'E'
println("before")
val x = if (run { echo hi }) 1 else 2
E
t group-cond-when "s:2:9: $GC write run { … }.ok() [D29]/2" <<'E'
println("before")
when { (run { echo hi }) -> println(1); else -> println(2) }
E
# every library method that uses the lambda's value refuses one ending in a command: inline before the script runs
t cmd-consumer-join "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([1].joinToString { run { echo hit } })
E
t cmd-consumer-assoc "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([1].associate { run { echo hit } })
E
t cmd-consumer-distinct "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([].distinctBy { run { echo hit } })
E
# kept in a val, before its first call: joinToString, a regex replace, let and ifEmpty whose value is used, and a
# lambda that ends in such a let; let and ifEmpty as statements run it
GU="uses the lambda's value, but the lambda ends in run { }, which runs the command and gives null;"
t cmd-consumer-stored "hit hit joinToString $GU $GW replace $GU $GW let $GU $GW ifEmpty $GU $GW map $GU $GW/0" <<'E'
val f = { run { echo hit } }
1.let(f)
[].ifEmpty(f)
try { println([1].joinToString(f)) } catch (e) { println(e.message) }
try { println("abc".replace("a".toRegex(), f)) } catch (e) { println(e.message) }
try { println(1.let(f)) } catch (e) { println(e.message) }
try { println([].ifEmpty(f)) } catch (e) { println(e.message) }
val g = { it.let { run { echo hit } } }
try { println([1].map(g)) } catch (e) { println(e.message) }
E

# a let or ifEmpty as a statement drops its value, so a try at the end of its lambda may end without one (no D28)
t cmd-dropped-try "1 1/0" <<'E'
[].ifEmpty { try { println(1) } catch (e) { 2 } }
1.let { try { println(1) } catch (e) { 2 } }
E
# a grouped if's last branch, unbraced, at the end of a lambda whose value is used: D29, as without the parentheses
t group-else-lambda "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([1].map { (if (false) 1 else run { echo hit }) })
E
t group-else-value "val [hit]/0" <<'E'
println((if (false) 1 else run { echo val }))
println([1].map { (if (false) 1 else run { echo hit }.text()) })
E
# a stored lambda that ends in x.let(f), f a stored lambda ending in a command, is refused too; comparators use the value
t cmd-consumer-named "map $GU $GW sortedWith $GU $GW [1] [1, 2]/0" <<'E'
val f = { run { echo hit } }
val g = { it.let(f) }
try { println([1].map(g)) } catch (e) { println(e.message) }
val c = { a, b -> run { echo hit } }
try { println([2, 1].sortedWith(c)) } catch (e) { println(e.message) }
val one = { 1 }
val h = { it.let(one) }
println([1].map(h), [2, 1].sortedWith { a, b -> a - b })
E
t cmd-consumer-cmp "s:2:1: $GV $GW [D29]/2" <<'E'
println("before")
println([2, 1].sortedWith { a, b -> run { echo hit } })
E

rm -rf "$T"
exit $bad

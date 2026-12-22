# SPDX-License-Identifier: MIT

# a lambda that uses it, called with no argument, is an error (Kotlin's it would be the outer one); map lambdas and repeat still pass theirs
t it-no-argument "s:2: this lambda uses it, but was called with no argument (a function's f(), getOrPut, ifEmpty … pass"\
" none), so it would be null; to use an outer lambda's it, name that parameter (forEach { x -> … x … }); to pass null, call"\
" f(null); or give the lambda a parameter { x -> … }/1" <<'E'
fun twice(f) { f(); f() }
["a"].forEach { twice { println("item $it") } }
E
t it-arguments "[5] 01 1 7/0" <<'E'
println([5].map { x -> [a: 1].getOrElse("b") { x } })
repeat(2) { print(it) }
println()
println([1].let { it.size }, [3, 4].sumOf { it } )
E
# Kotlin's destructured lambda parameter names the map's k, v
t lambda-destructure "s:2:13: a lambda's parameters have no parentheses (no destructuring): a map's forEach, map, filter … give"\
" the key and the value, { k, v -> … }; for a list of pairs write { p -> val (k, v) = p … } [D2]/2" <<'E'
val m = [a: 1]
m.forEach { (k, v) -> println(k) }
E
# --${flag?} is the option or no argument; quoted and other words keep the empty piece; empty text is refused
t dash-maybe "<a><b> <a><--><b><x--><--name=> <a><--verbose><-verbose><b> argument 3 of printf is only dashes ('--'): for no"\
" option give null, not empty text: --\${flag?} with flag = if (v) \"verbose\" else null <--x>/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message) } }
var flag: String? = null
run { printf '<%s>' a --${flag?} b }
println()
run { printf '<%s>' a "--${flag?}" b x--${flag?} --name=${flag?} }
println()
flag = "verbose"
run { printf '<%s>' a --${flag?} -${flag?} b }
println()
flag = ""
t { run { printf '<%s>' a --${flag?} b } }
val v = "x"
run { printf '<%s>' --$v }
println()
E

# text that reads as a number + a number is an error (a literal on the left too); regex replacement text with $ or \; glob ** and braces; empty re
t text-plus-number "'+' joins the text \"8\" with 1, giving \"81\"; for the sum, if it fits, write s.toInt() + n; to join"\
" write \"\$s\$n\" or s + n.toString() '+' joins the text \"8\" with 1, giving \"81\"; for the sum, if it fits, write"\
" s.toInt() + n; to join write \"\$s\$n\" or s + n.toString() v2 9 88 a8 81 34/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val n = run { echo 8 }
t { n + 1 }
t { "8" + 1 }
t { "v" + 2 }
t { n.toInt() + 1 }
t { "$n$n" }
t { "a" + n }
t { n + "1" }
t { run { echo 3 } + run { echo 4 } }
E
# "10" + 5 and the same text named follow one rule; each rewrite the
# messages name works when pasted with s and n (or x) bound to the operands
t plus-literal-named "same same 15 105 105 15 1005 10.5 3001/3 101/3 anull a nulla a 1/3a 0.5…a qty=5 x1/0" <<'E'
fun m(f) = try { f(); "ok" } catch (e) { e.message }
println(if (m { "10" + 5 } == m { val s = "10"; s + 5 }) "same" else "differs", if (m { " 10 " + 5 } == m { val s = " 10 "; s + 5 }) "same" else "differs")
var s = "10"
val n = 5
println(s.toInt() + n, "$s$n", s + n.toString())
s = " 10 "
println(s.trim().toInt() + n)
s = "1e3"
println(s.toRational() + n, "10".toInt() + 0.5.toDouble())
println(("1e3".toRational() + 1 / 3).toString(), "10" + (1 / 3).toString())
val x = null
println("a" + x.toString(), "a" + (x ?: ""), x.toString() + "a", (x ?: "") + "a")
val q = 1 / 3
println(q.toString() + "a", "${1 / 2}…" + "a", "qty=" + 5, "x" + 1)
E
t plus-advice "s:2: '+' joins the text \"10\" with 5, giving \"105\"; for the sum, if it fits, write s.toInt() + n; to join"\
" write \"\$s\$n\" or s + n.toString() s:4: '+' joins the text \" 10 \" with 5, giving \" 10 5\"; for the sum, if it fits,"\
" write s.trim().toInt() + n; to join write \"\$s\$n\" or s + n.toString() s:6: '+' between the text \"1e3\" and 1/3, a"\
" fraction with no decimal form: for the sum, if it fits, write s.toRational() + n; to join write s + n.toString() s:7: '+'"\
" joins text with null; to show the word null write s + x.toString(), if nothing is meant s + (x ?: \"\") s:8: '+' cannot"\
" join null and a string; to show the word null write x.toString() + s, if nothing is meant (x ?: \"\") + s s:9: '+' cannot"\
" join a rational and a string; to join in this order write x.toString() + s/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
t { println("10" + 5) }
val s = " 10 "
t { println(s + 5) }
val n = 1 / 3
t { println("1e3" + n) }
t { println("a" + null) }
t { val x = null; println(x + "a") }
t { println(n + "a") }
E
# text that reads as a number too large or small to keep exactly is still a number to '+' and '=='
# ("1e20" + 1 gave "1e201" while "1e18" + 1 was the error), and the advice is a Double's; text that
# toRational and toDouble refuse joins (0x10, 1_000, 1/0, ., 1e)
t plus-big-text "s:3: '+' joins the text \"1e20\" with 1, giving \"1e201\"; for an approximate sum write s.toDouble() + n;"\
" to join write \"\$s\$n\" or s + n.toString() s:4: '+' joins the text \"9223372036854775808\" with 1, giving"\
" \"92233720368547758081\"; for an approximate sum write s.toDouble() + n; to join write \"\$s\$n\" or s + n.toString() s:5:"\
" '+' joins the text \"1e400\" with 1, giving \"1e4001\"; for an approximate sum write s.toDouble() + n; to join write"\
" \"\$s\$n\" or s + n.toString() s:6: '+' joins the text \"99999999999999999999/3\" with 1, giving"\
" \"99999999999999999999/31\"; to join write \"\$s\$n\" or s + n.toString() s:7: '+' cannot join an integer and a string; to"\
" join in this order write x.toString() + s or \"\$x\$s\"; for an approximate sum write x + s.toDouble() s:8: '==' compares"\
" the text \"1e-400\" with the number 0, which are never equal in dialectsh script (text is not read as a number): for the"\
" number write s.toDouble() (approximate), for the text n.toString() 0x101 1_0001 1/01 .1 1e1 1e+20 9.223372036854776e+18/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
fun big(s) = s
t { println(big("1e20") + 1) }
t { println(big("9223372036854775808") + 1) }
t { println("1e400" + 1) }
t { println(big("99999999999999999999/3") + 1) }
t { println(1 + big("1e20")) }
t { println(big("1e-400") == 0) }
println(big("0x10") + 1, big("1_000") + 1, big("1/0") + 1, big(".") + 1, big("1e") + 1)
println(big("1e20").toDouble() + 1, big("9223372036854775808").toDouble() + 1)
E
# a run of zeros inside the digits is skipped once from the end, not retried at each start (40000 zeros took 3.3 s)
printf 'val s = "1" + "0".repeat(200000) + "1"\n'\
'println(try { s + 1 } catch (e) { "E" }, try { s == 1 } catch (e) { "E" }, try { s.toRational() } catch (e) { "no" })\n' > zeros.dsh
got=$(timeout 2 "$D" zeros.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "E E no /0" ]; then
  echo "ok zeros-linear"
else
  echo "BAD zeros-linear: $(printf %s "$got" | cut -c1-200)"; bad=1
fi
# a stored lambda carries the shape map { } sees inline (an empty table keeps its CSV
# header); -0.0 keeps its sign in a table cell as parseJson keeps it; a JSON number past the exact range is the same
# Double from parseJson and the table reader; abs(-0.0) is 0.0; removeIf whose predicate changes the size is an
# error, not a lost element; the advice literal 9223372036854775808.0.toDouble() compiles; decimal(17, "up") of 1.25e-17
t lua-shapes-numbers "\"b\\n\" \"b\\n\" [a] [[b: 1], [b: 2]] [b: 3] {\"x\":-0.0} {\"x\":-0.0} [{\"x\":-0.0}] true"\
" 1.0000000000000002e+20 1.0000000000000002e+20 -0.0 -0.0 true 0.1 [1.0000000000000002e+20, 1.2345678901234567e-30, 1e+300]"\
" 0.0 Infinity 2.5 removeIf: the lambda added or removed elements of the list while removeIf went through it; change a copy,"\
" or collect the changes and apply them after [1, 2, 3, 4] 9.223372036854776e+18 0.00000000000000002 0.00000000000000001/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
fun empty() { return ["{\"a\":1}"].asSequence().jsonLinesStream().filter { false } }
val f = { [b: it.a] }
val g = { r -> r }
println(empty().map { [b: it.a] }.toTable().toCsv().toJson(), empty().map(f).toTable().toCsv().toJson(), empty().map(g).toTable().columns(), [1, 2].map { [b: it] }, f([a: 3]))
val z = "{\"x\":-0.0}"
println(z.parseJson().toJson(), [z].asSequence().jsonLinesStream().toTable().toJsonLines().trim(), [z].asSequence().jsonLinesStream().toList().toJson())
val w = "{\"id\":1.0000000000000001e20,\"z\":-0.0,\"r\":0.1}"
val pj = w.parseJson()
val tr = [w].asSequence().jsonLinesStream().toTable()[0]
println(pj.id == tr.id, pj.id, tr.id, pj.z, tr.z, pj.r == tr.r, tr.r)
println("[1.0000000000000002e20, 1.2345678901234567e-30, 1e300]".parseJson())
println(abs(-0.0.toDouble()), pow(abs(-0.0.toDouble()), -1), abs(-2.5.toDouble()))
val xs = [1, 2, 3]
t { xs.removeIf { if (it == 2) xs.add(4); false } }
println(xs)
println(9223372036854775808.0.toDouble(), 1.25e-17.toDouble().decimal(17, "up"), 1.25e-17.toDouble().decimal(17, "down"))
E
printf '#!/bin/sh\nexec "%s" --untrusted "$@"\n' "$D" > d2; chmod +x d2
# a one-parameter function behind a declared type, a hoisted stub or a forward
# definition gets a map's entry as written inline (a two-parameter function is the control), and keeps a table
# map's shape; a function with more parameters than its declared type is refused where it is bound; defaults count as given
tb typed-fn-entry "[a, b] [a, b] [b: 2] 1 [a, b] [p:a, p:b] [a, b] [true, true] [true, true] [true, true] [true, true] [a:"\
" 1, b: 2] 2 [a: true, b: true] [key: a, value: 1] [key: b, value: 2] [1, 2] [a, b] [[key: a, value: 1], [key: b, value: 2]]"\
" [a, b] [a, b] [a, b] [a!, b!] k! 5 val bad is declared (Any) -> Any, but its value is a function of 2 parameters, and the"\
" type gives one; declare the type with 2, or give the function one: { x -> … } val one is declared (Any) -> Any, but its"\
" value is a function of 2 parameters, and the type gives one; declare the type with 2, or give the function one: { x -> … }"\
" val none is declared () -> Any, but its value is a function of one parameter, and the type gives none; declare the type"\
" with one, or give the function none: { … } \"b\\n\" [[b: 1]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val m = [a: 1, b: 2]
val f1: (Map) -> String = { it.key }
val f2: (Map) -> String = { e -> e.key }
val f3: (Map) -> Boolean = { it.value > 1 }
println(m.map(f1), m.map(f2), m.filter(f3), m.count(f3))
data class Box(val f: (Map) -> String)
println(m.map(Box({ it.key }).f))
val prefix = "p:"
fun keyOf(e) = prefix + e.key
println(m.map(keyOf))
fun go() { fun a(e) = b(e); fun b(e) = e.key; return m.map(b) }
println(go())
val f = { it is Map }
val g: (Any) -> Boolean = f
println(m.map(f), m.map(g), m.map { g(it) }, m.entries.map(g))
println(m.filter(g), m.count(g), m.mapValues(g))
val p: (Any) -> Boolean = { println(it); it is Map }
m.forEach(p)
val g2: (Any, Any) -> Any = { k, v -> v }
println(m.map(g2))
fun app(h: (Map) -> String) = m.map(h)
println(app { it.key })
val id: (Any) -> Any = { it }
println(m.map(id))
fun mk(): (Map) -> String = { it.key }
println(m.map(mk()))
val fs: List<(Map) -> String> = [{ it.key }]
println(m.map(fs[0]))
val n: ((Map) -> String)? = { it.key }
println(m.map(n!!))
fun dflt(e, s = "!") = e.key + s
val d: (Map) -> String = dflt
println(m.map(d), d([key: "k"]))
val five: () -> Int = { 5 }
println(five())
t { val bad: (Any) -> Any = { a, b -> b }; bad }
t { val two: (Any, Any) -> Any = { a, b -> b }; val one: (Any) -> Any = two; one }
t { val none: () -> Any = { a -> a }; none }
fun empty() { return ["{\"a\":1}"].asSequence().jsonLinesStream().filter { false } }
val shp: (Any) -> Any = { [b: it.a] }
println(empty().map(shp).toTable().toCsv().toJson(), [[a: 1]].map(shp))
E
# a lambda that adds or removes elements of the list or map a method goes through is an error at once (L1-L5;
# a removal and an insertion together too); L3, a predicate that throws, leaves the list as it was
tb list-callback-changes "removeIf: the lambda added or removed elements of the list while removeIf went through it; change"\
" a copy, or collect the changes and apply them after removeIf: the lambda added or removed elements of the list while"\
" removeIf went through it; change a copy, or collect the changes and apply them after [1, 2, 3] removeAll: the lambda added"\
" or removed elements of the list while removeAll went through it; change a copy, or collect the changes and apply them"\
" after retainAll: the lambda added or removed elements of the list while retainAll went through it; change a copy, or"\
" collect the changes and apply them after sortBy: the lambda added or removed elements of the list while it was being"\
" sorted; sort a copy (sortedBy, sortedWith) map: the lambda added or removed elements of the list while map went through"\
" it; change a copy, or collect the changes and apply them after filter: the lambda added or removed elements of the list"\
" while filter went through it; change a copy, or collect the changes and apply them after count: the lambda added or"\
" removed elements of the list while count went through it; change a copy, or collect the changes and apply them after map:"\
" the lambda added or removed elements of the map while map went through it; change a copy, or collect the changes and apply"\
" them after [2, 4, 6] [2, 3] 2 true true true 2 [[2, 3], [1]] 3 6 true [1, 3] [1, 2, 3]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val l1 = [1, 2, 3]
t { l1.removeIf { if (it == 1) l1.clear(); false } }
val l2 = [1, 2, 3]
t { l2.removeIf { if (it == 2) { l2.removeAt(0); l2.add(4) }; it == 2 } }
val l3 = [1, 2, 3]
try { l3.removeIf { if (it == 3) throw "stop"; it == 1 } } catch (e) { println(l3) }
val l4 = [1, 2, 3]
t { l4.removeAll { if (it == 1) l4.clear(); false } }
val l5 = [1, 2, 3]
t { l5.retainAll { if (it == 1) l5.clear(); true } }
val s = [3, 1, 2]
t { s.sortBy { if (it == 1) { s.removeAt(0); s.add(9) }; it } }
val a = [1, 2, 3]
t { a.map { if (it == 1) a.clear(); it } }
val b = [1, 2, 3]
t { b.filter { if (it == 1) b.clear(); true } }
val c = [1, 2, 3]
t { c.count { if (it == 2) { c.removeAt(0); c.add(7) }; true } }
val m = [a: 1, b: 2]
t { m.map { k, v -> m.remove("b"); k } }
val x = [1, 2, 3]
val o = []
x.forEach { o.add(it) }
println(x.map { it * 2 }, x.filter { it > 1 }, x.count { it > 1 }, x.any { it > 2 }, x.all { it > 0 }, x.none { it > 5 }, x.find { it == 2 }, x.partition { it > 1 }, x.maxBy { it }, x.fold(0) { p, q -> p + q }, x.removeIf { it == 2 }, x, o)
E
# joinToString's transform and a Sequence over a list may not add or remove elements of the
# list (a removal and an insertion together too); a local fun named before its definition has its parameters for a
# declared function type and a map's method already; a float cell "-0.0" or "-0" keeps its sign; a quoted number in
# an XML selector's order is read by the number grammar ("2e0" as "2")
tb lua-list-changes "joinToString: the lambda added or removed elements of the list while joinToString went through it;"\
" change a copy, or collect the changes and apply them after joinToString: the lambda added or removed elements of the list"\
" while joinToString went through it; change a copy, or collect the changes and apply them after joinToString: the lambda"\
" added or removed elements of the list while joinToString went through it; change a copy, or collect the changes and apply"\
" them after the list changed while a Sequence over it was read (an element added or removed), so an element would be"\
" skipped or seen twice; read a copy: l.toList().asSequence() the list changed while a Sequence over it was read (an element"\
" added or removed), so an element would be skipped or seen twice; read a copy: l.toList().asSequence() the value of getb is"\
" declared (Any) -> Any, but its value is a function of 2 parameters, and the type gives one; declare the type with 2, or"\
" give the function one: { x -> … } [k=1] [[[key: k, value: 1], 2]] 1, 2 1, 2 -0.0 -0.0 0 {\"x\":-0.0} sel ..t[? it.@v <"\
" \"2e0\"]: '<' between XML text and the string \"2e0\" compares text (\"10.0\" < \"2\"); compare with a number: write 2e0"\
" without quotes sel ..t[? it.@v < \"2.5E+0\"]: '<' between XML text and the string \"2.5E+0\" compares text (\"10.0\" <"\
" \"2\"); compare with a number: write 2.5E+0 without quotes 0 1/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val a = [1, 2, 3]
t { a.joinToString(",") { if (it == 1) a.removeAt(0); it.toString() } }
val b = [1, 2, 3]
t { b.joinToString { if (it == 1) b.clear(); it.toString() } }
val c = [1, 2, 3]
t { c.joinToString { if (it == 3) c.add(4); it.toString() } }
val d = [1, 2, 3]
t { d.asSequence().map { if (it == 1) { d.removeAt(2); d.add(9) }; it }.toList() }
val e = [1, 2, 3]
t { e.asSequence().joinToString { if (it == 3) { e.removeAt(0); e.add(9) }; it.toString() } }
fun go() { fun getb(): (Any) -> Any = b; val g = getb(); fun b(x, y) = [x, y]; return [k: 1].map(g) }
t { go() }
fun go1() { fun getb() = b; val g = getb(); fun b(x) = x.key + "=" + x.value; return [k: 1].map(g) }
fun go2() { fun getb(): (Any) -> Any = b; val g = getb(); fun b(x, y = 2) = [x, y]; return [k: 1].map(g) }
println(go1(), go2(), [1, 2].joinToString { it.toString() }, [1, 2].asSequence().joinToString())
val v = Table.fromCsv("x\n-0.0\n-0\n0\n", types = [x: "float"])
println(v[0].x, v[1].x, v[2].x, [x: v[0].x].toJson())
val doc = "<r><t v=\"10\"/></r>".parseXml()
t { sel { ..t[? it.@v < "2e0"] }.findAll(doc).size }
t { sel { ..t[? it.@v < "2.5E+0"] }.findAll(doc).size }
println(sel { ..t[? it.@v < 2e0] }.findAll(doc).size, sel { ..t[? it.@v < "x2"] }.findAll(doc).size)
E
# decimal(n, mode) rounds the shortest digits of a Double for every mode, so only the result must fit
tb decimal-modes "0.000333333333333333 0.000333333333333333 0.000333333333333333 0.00033333333333333 0.000333333333333334"\
" 0.000000000000000001 0 0 -0.000000000000000001 0 0.12 0.13 -0.12 0.14 0.13 1 -1 10 0 2 4 decimal: 1e+300 rounded to 2"\
" places is too large to keep exactly; for text write \"%.2f\".format(x)/0" <<'E'
val x = 1.toDouble() / 3000
println(x.decimal(18), x.decimal(18, "half-up"), x.decimal(18, "floor"), x.decimal(17, "half-even"), x.decimal(18, "up"))
val y = 1e-25.toDouble()
println(y.decimal(18, "up"), y.decimal(18, "down"), y.decimal(18, "half-up"), (-y).decimal(18, "floor"), (-y).decimal(18, "ceiling"))
val h = 0.125.toDouble()
println(h.decimal(2, "half-even"), h.decimal(2, "half-up"), (-h).decimal(2, "half-even"), 0.135.toDouble().decimal(2, "half-even"), 0.1251.toDouble().decimal(2, "half-even"))
println(0.999.toDouble().decimal(2, "up"), (-0.999).toDouble().decimal(2, "floor"), 9.995.toDouble().decimal(2, "ceiling"), (-0.001).toDouble().decimal(2, "ceiling"), 2.5.toDouble().decimal(0, "half-even"), 3.5.toDouble().decimal(0, "half-even"))
println(try { 1e300.toDouble().decimal(2, "floor") } catch (e) { e.message })
E
# items 8, 9: one number grammar for text (sign, digits, one .digits, an exponent with a digit, a/b); the advice names
# a conversion that reads the text; a fraction with no decimal form is not "joined"
tb number-text-messages "'1+2' is not a number (12, -0.5, 1e-3 or 2/3) '1.2.3' is not a number (12, -0.5, 1e-3 or 2/3) '1e'"\
" is not a number (12, -0.5, 1e-3 or 2/3) '1/0' is not a number: its denominator is 0 '99999999999999999999/3' is too large"\
" for an exact fraction (dialectsh's numbers keep a numerator and a denominator of 64 bits each) '1e20' is not a number that"\
" fits exactly in 64 bits; for an approximate value s.toDouble() '1_000' is not a number (no _ in text) 1.5 1 '+' between"\
" the text \"10\" and 1/3, a fraction with no decimal form: for the sum, if it fits, write s.toInt() + n; to join write s +"\
" n.toString() '+' joins the text \"10\" with 0.25, giving \"100.25\"; for the sum, if it fits, write s.toInt() + n; to join"\
" write \"\$s\$n\" or s + n.toString() a map has no method 'none'; dialectsh script says entries.none { }/0" <<'E'
for (s in ["1+2", "1.2.3", "1e", "1/0", "99999999999999999999/3", "1e20", "1_000", " 1.5 ", "1."]) println(try { s.toRational() } catch (e) { e.message })
println(try { "10" + (1 / 3) } catch (e) { e.message })
println(try { "10" + (1 / 4) } catch (e) { e.message })
println(try { [a: 1].none { true } } catch (e) { e.message })
E
tb eq-text-hint-double "s:1:16: '==' compares text with a number, which are never equal in dialectsh script (text is not read"\
" as a number): for the number write s.toDouble() (approximate), for the text n.toString() [D2]/2" <<'E'
println("1e20" == 1)
E
tb eq-text-hint-trim "s:1:16: '==' compares text with a number, which are never equal in dialectsh script (text is not read as"\
" a number): for the number write s.trim().toInt(), for the text n.toString() [D2]/2" <<'E'
println(" 10 " == 1)
E
tb eq-text-not-number "false false/0" <<'E'
println("1/0" == 1, "1+2" == 1)
E
# items 5, 9: a long run of zeros inside a number (M.dnorm) and a long zone-like tail (toEpoch) are read once: each took
# seconds at 50000 digits, 50 s together; trusted and untrusted, well inside 5 s
cat > lin.dsh <<'E'
val n = "1." + "0".repeat(50000) + "1"
fun t(f) = try { f(); "value" } catch (e) { "E" }
println(t { "[$n]".parseJson() }, t { "x: $n".parseYaml() }, t { "{\"x\":$n}".parseJsonLines() }, t { Table.fromJsonLines("{\"x\":$n}") }, t { n.toRational() })
println(t { ("2020-01-01 01+" + "1".repeat(50000) + "X").toEpoch() })
E
for lv in "" --untrusted; do got=$(timeout 5 "$D" $lv lin.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "E E E E E E /0" ]; then
  echo "ok zeros-inside-linear$lv"
else
  echo "BAD zeros-inside-linear$lv: $(printf %s "$got" | cut -c1-200)"; bad=1
fi
done
# text with a long run of digits is read once, not repartitioned (a pattern with three optional digit runs took cubic
# time: 1600 digits and an X took 11 s): 100 KB of digits and an X, literal and named, plus 1, toRational and ==,
# well inside 2 s
z=$(printf '%0100000d' 0)
printf 'println(("%sX" + 1).length)\nval s = "%sX"\n'\
'println((s + 1).length, s == 5, s in [1], try { s.toRational() } catch (e) { "no" })\n'\
'println("%s1".toRational() == 1)\n' "$z" "$z" "${z%0}" > big.dsh
got=$(timeout 2 "$D" big.dsh </dev/null 2>&1; echo "/$?")
if [ "$(printf %s "$got" | tr '\n' ' ')" = "100002 100002 false false no true /0" ]; then
  echo "ok digits-linear"
else
  echo "BAD digits-linear: $(printf %s "$got" | cut -c1-200)"; bad=1
fi
# the same in the other readers of number text, each split once instead of by optional digit runs (20 KB of
# digits and an X took 1-6 s each, 40 KB here): nu's into duration (a number, a term) and from csv (the store's
# reader, and the list reader after a repeated header), bash's read -t and TMOUT, and a number in a sel query
printf '%040000d' 0 > z.txt
printf '%s\n' 'let z = (open --raw z.txt)' 'print (try { $"($z)X" | into duration } catch { "no" }) (try { $"($z).5.5sec" | into duration } catch { "no" })' \
  'print ($"a\n($z)X\n" | from csv | get a.0 | str length) ($"a,a\nx,($z)X\n" | from csv | get a.0 | str length)' > big.nu
printf 'println(sel { .[? it == 1%se] })\n' "$(cat z.txt)" > bigsel.dsh
got=$(z=$(cat z.txt)X; timeout 2 "$D" --dialect nu big.nu </dev/null 2>&1; echo "/$?"
  timeout 2 "$D" --dialect bash -c 'read -t "$1" x; echo $?; TMOUT=$1; read x <<< hi; echo $x' bash "$z" </dev/null 2>&1 |
    sed 's/^.*read: 0*X:/read: 0X:/'; echo "/$?"
  timeout 2 "$D" bigsel.dsh </dev/null > bigsel.out 2>&1; st=$?; sed '/^  [ 0-9]* | /d' bigsel.out; echo "/$st")
if [ "$(printf %s "$got" | tr '\n' ' ')" = \
    "no no 40001 40001 /0 read: 0X: invalid timeout specification 1 hi /0 bigsel.dsh:1:25: sel: a JSON number expected [D1] /2" ]; then
  echo "ok digits-linear-readers"
else
  echo "BAD digits-linear-readers: $(printf %s "$got" | cut -c1-300)"; bad=1
fi
t regex-replace-text "a!b cost: \$5 replace(re, text) puts the text in as it is, but Kotlin (and sed) would read '\$1' in it"\
" as a group; for a group write a lambda: replace(re) { it.groups[1] }; for the text as it is, give it from a lambda: replace(re) { text } xb/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "ab".replace(re { (a) }) { it.groups[1] + "!" } }
val price = "\$5"
t { "cost: X".replace(re { X }) { price } }
t { "ab".replace(re { (a) }, "\$1") }
t { "ab".replace(re { a }, "x") }
E
t glob-refusals "[] glob: no brace expansion; join two globs: glob(\"*.png\") + glob(\"*.jpg\"); a literal brace is \\{ [a{x,y}.txt] [a{x,y}.txt]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
run { touch "a{x,y}.txt" }
t { glob("g/**/*.png") }
t { glob("*.{png,jpg}") }
t { glob("a\\{x,y}.txt") }
t { glob("a[{]x,y}.txt") }
E
t re-empty "s:1: re { } is empty, which matches between every two characters; the blanks at its ends are not part of it: a space is [ ] or \\x20/1" <<'E'
val r = re { }
E
# sh's habits outside a command, and a grep that found nothing
t sh-habits-hints "s:1:9: \${x:-default} is x ?: default in dialectsh script (env.NAME ?: default for the environment) [D2]/2" <<'E'
val s = ${SRC:-/tmp}
E
t grep-none-hint "s:1: grep: exit status 1 (grep found no line: .ok() tests for one, .allow([grep: 1]) takes none as success)/1" <<'E'
val n = run { grep -c zzz /dev/null }
E
t watch-value "s:3: the watch body's value decides: false stops watching, true or nothing goes on; it gave 5 (end the body"\
" with a Boolean, or a statement) s:2: the job 'sh' was still running and is ended, as the script ends/1" <<'E'
run { mkdir -p wsrc; touch wsrc/a.txt }
val j = run { sh -c "sleep 0.5; touch wsrc/b.txt" }.start()
watch(["wsrc/*.txt"]) { 5 }
E
t return-label-hint "s:1:38: dialectsh script has no labels (return@name): a lambda's value is its last expression; leave it"\
" early with if/else; return leaves the enclosing fun [D2]/2" <<'E'
val f = { x: Int -> if (x > 0) return@f 1; 2 }
E

# design note item 7: isDone, waitAny, a started job's timeout, stdin
t job-pool "false false b ok c: sleep: timed out after 0.9 s a ok true waitAny: element 1 is an integer, not a job (val j ="\
" run { … }.start()) isDone() on a detached job: nobody watches it any more/0" <<'E'
val t0 = now()
val a = run { sleep 2 }.start()
val b = run { sleep 0.2 }.start()
val c = run { sleep 9 }.timeout(0.9).start()
println(a.isDone(), b.isDone())
val pool = [a, b, c]
while (pool.isNotEmpty()) {
  val j = waitAny(pool)
  pool.remove(j)
  val name = if (j === a) "a" else if (j === b) "b" else "c"
  try { j.wait(); println("$name ok") } catch (e) { println("$name: ${e.message}") }
}
println(now() - t0 < 8)
try { waitAny([1]) } catch (e) { println(e.message) }
val d = run { sleep 0.1 }.start()
d.detach()
try { d.isDone() } catch (e) { println(e.message) }
E
t job-timeout-detach "s:2: a job with .timeout cannot be detached: nobody would end it; put the timeout command in the"\
" block: run { timeout 3 cmd }.start().detach() s:1: the job 'sleep' was still running and is ended, as the script ends/1" <<'E'
val j = run { sleep 1 }.timeout(0.2).start()
j.detach()
E
# probe 2: result() of a captured job that ran out of time raises the Timeout, as .timeout(s).result() does
t job-timeout-result "sh: timed out after 0.2 s timeout sleep: timed out after 0.2 s/0" <<'E'
val j = run { sh -c "echo hi; sleep 3" }.timeout(0.2).capture().start()
try { println(j.result()) } catch (e: Timeout) { println(e.message, e.why) }
try { println(run { sleep 3 }.timeout(0.2).result()) } catch (e: Timeout) { println(e.message) }
E
# stdin: the script's own input, read as it comes (CRLF ends a line), then the rest is empty
cat > si.dsh <<'E'
var n = 0
for (line in stdin) { n += 1; print("[$line]") }
println(n, stdin.text().length, stdin.lines())
E
got=$(printf 'a\r\nb\nc' | timeout 15 "$D" si.dsh 2>&1 | tr '\n' ' ')
if [ "$got" = "[a][b][c]3 0 [] " ]; then echo "ok stdin"; else echo "BAD stdin: got '$got'"; bad=1; fi
printf 'name\nage\n\n' > si.in
cat > si.dsh <<'E'
for (line in stdin) { if (line.isEmpty()) break }
println(stdin.readLine()?.toJson())
E
got=$(timeout 15 "$D" si.dsh < si.in 2>&1)
if [ "$got" = null ]; then echo "ok stdin-break-eof"; else echo "BAD stdin-break-eof: got '$got'"; bad=1; fi
printf 'header\r\na\nb\n' > si.in
cat > si.dsh <<'E'
for (line in stdin) { print(line + " "); break }
println(run { wc -l }.toInt(), stdin.lines())
E
got=$(timeout 15 "$D" si.dsh < si.in 2>&1)
if [ "$got" = "header 2 []" ]; then echo "ok stdin-break-command"; else echo "BAD stdin-break-command: got '$got'"; bad=1; fi
printf 'println(stdin.text() + "|")\n' > si.dsh
got=$(printf 'x\ny\n\n' | timeout 15 "$D" si.dsh 2>&1 | tr '\n' ' ')
if [ "$got" = "x y| " ]; then echo "ok stdin-text"; else echo "BAD stdin-text: got '$got'"; bad=1; fi

# a JSON integer past 64 bits is an error (it was a rounded Double); parse errors name line and column
t json-bigint "parseJson: line 1, column 8: the integer 9300000000000000001 does not fit in dialectsh's integers (64 bits,"\
" -9223372036854775808 to 9223372036854775807); as a Double it would be rounded. Best quote the id where the JSON is made;"\
" or quote it first: s.replace(re { ([:\\[,]\\s*)(-?\\d{19,})(?=\\s*[,\\]}]) }) { it.groups[1] + \"\\\"\" + it.groups[2] +"\
" \"\\\"\" } [x: 9223372036854775807, y: -9223372036854775808, w: 4611686018427387904, z: 1e+19] parseJson: line 3, column"\
" 8: unexpected '}' {\"id\": \"5000000000000000001\", \"n\": [ \"-9300000000000000000\", 1, 1000000000000000000.5 ]}/0" <<'E'
try { """{"id": 9300000000000000001}""".parseJson() } catch (e) { println(e.message) }
println("""{"x": 9223372036854775807, "y": -9223372036854775808, "w": 4611686018427387904, "z": 1e19}""".parseJson())
try { "{\n  \"a\": 1,\n  \"b\": }".parseJson() } catch (e) { println(e.message) }
val s = """{"id": 5000000000000000001, "n": [ -9300000000000000000, 1, 1000000000000000000.5 ]}"""
println(s.replace(re { ([:\[,]\s*)(-?\d{19,})(?=\s*[,\]}]) }) { it.groups[1] + "\"" + it.groups[2] + "\"" })
E
# RFC 8259's number grammar in both JSON readers: no leading zero, a digit after '.' and in an exponent
t json-number-grammar "parseJson: line 1, column 2: JSON numbers have no leading zero parseJson: line 1, column 2: a JSON"\
" number needs a digit after '.' parseJson: line 1, column 2: a JSON number needs a digit after '.' parseJson: line 1,"\
" column 1: a JSON number needs a digit in its exponent parseJson: line 1, column 1: a JSON number expected [-0.0, 100, 0, 0, 0.0005]/0" <<'E'
for (s in ["[01]", "[1.]", "[1.e2]", "1e", "-", "[-0.0, 1E+2, 0, -0, 0.5e-3]"]) {
  try { println(s.parseJson()) } catch (e) { println(e.message) }
}
E
t json-block-grammar "s:1:17: a JSON number needs a digit after '.' [J2]/2" <<'E'
println(json { [1., 2] })
E
t json-block-exponent "s:1:17: a JSON number needs a digit in its exponent [J2]/2" <<'E'
println(json { [1e, 2] })
E
t json-block-bigint "s:1:41: the integer -12345678901234567890 does not fit in dialectsh's integers (64 bits,"\
" -9223372036854775808 to 9223372036854775807); for an approximate value write a Double: -12345678901234567890.0 [J2]/2" <<'E'
println(json { [1, -12345678901234567890] })
E
t null-plus-hint "'+' cannot join null and an integer; a missing map key reads null: m[k] = (m[k] ?: 0) + 1, or"\
" m.getOrDefault(k, 0) s:4: a list has no method 'indexOfFirst'; dialectsh script says indices.firstOrNull { pred(xs[it]) } ?: -1/1" <<'E'
val m = [:]
try { m["k"] += 1 } catch (e) { println(e.message) }
val xs = [3, 4]
xs.indexOfFirst { it > 3 }
E

# D28 for a stored lambda: one that ends in a try where one body gives a value and the other none is refused by a
# method that uses its value, as written inline it is a compile error; forEach, a direct call and a lambda that ends the
# catch with null are unchanged (refactoring invariance, job SIMP1)
M28C="uses the lambda's value, but the lambda ends in a try where the try gives a value and the catch gives none, so its"\
" value would be a quiet null when it fails; end the catch with a value (null if that is meant)"
M28T="uses the lambda's value, but the lambda ends in a try where the catch gives a value and the try gives none, so its"\
" value would be a quiet null when it works; end the try with a value (null if that is meant)"
tb d28-stored "map $M28C filter $M28T no no null 2 map $M28C map $M28C no [1, null]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val f = { try { it.toInt() } catch (e) { println("no") } }
val g = { try { println(it) } catch (e) { "bad" } }
t { ["1", "x"].map(f) }
t { ["1"].filter(g) }
["1", "x"].forEach(f)
println(f("x"), f("2"))
val h: (String) -> Int? = f
t { ["1"].map(h) }
fun applyAll(xs, cb) = xs.map(cb)
t { applyAll(["1"]) { try { it.toInt() } catch (e) { println("no") } } }
val k = { try { it.toInt() } catch (e) { println("no"); null } }
println(["1", "x"].map(k))
E
# a table map lambda's columns for an empty input: a val the lambda gives as its value has the shape of its value
tb shape-local-val "[b] [b] [b]/0" <<'E'
fun empty() { return ["{\"a\":1}"].asSequence().jsonLinesStream().filter { false } }
val f = { val r = [b: it.a]; r }
println(empty().map { [b: it.a] }.toTable().columns(), empty().map { val r = [b: it.a]; r }.toTable().columns(), empty().map(f).toTable().columns())
E
# Kotlin's infix words get their hint in a val's initializer too, as in an argument
t infix-in-val "s:1:11: write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators [D2]/2" <<'E'
val x = 1 and 3
E
t infix-in-val-shl "s:1:11: dialectsh script has no bitwise operators (shl); for powers of two write x * pow(2, n) [D2]/2" <<'E'
val y = 2 shl 1
E

# SPDX-License-Identifier: MIT

# "$m.key" with a map, a list or a File that has the member is an error naming
# ${m.key}; text and numbers keep Kotlin's meaning
t template-dot "a.txt 3.5 1 dir/x.tmp x a. \"\$m.key\" shows all of m (a map), then the text \".key\"; for the member write"\
" \${m.key}, for the text after the value \${m}.key \"\$xs.size\" shows all of xs (a list), then the text \".size\"; for the"\
" member write \${xs.size}, for the text after the value \${xs}.size \"\$p.name\" shows all of p (a P), then the text"\
" \".name\"; for the member write \${p.name}, for the text after the value \${p}.name \"\$f.name\" shows all of f (a File),"\
" then the text \".name\"; for the member write \${f.name}, for the text after the value \${f}.name/0" <<'E'
val name = "a"
val n = 3
val m = [key: 1]
val xs = [1, 2]
data class P(val name: String)
val p = P("z")
val f = File("dir/x")
println("$name.txt $n.5 ${m.key} $f.tmp ${f.name} $name.")
for (s in [{ "$m.key" }, { "$xs.size" }, { "$p.name" }, { "$f.name" }]) { try { println(s()) } catch (e) { println(e.message) } }
E
# "$x.w" is an error for every built-in object that has the member w (a range, Bytes,
# a regex, env, math, an XmlNode, script, an Error), a method named as a call; without the member the text stays
# (t/dsh/stdlib.sh has it at levels 2 and 3)
t template-dot-objects "a.txt 1..3.foo Bytes(size=2).foo a+.foo env.NO_SUCH_VAR_DOT math.foo XmlNode(#document).foo"\
" script.foo \${r.last} \${r.map()} \${b.size} \${b.toHex()} \${rx.pattern} \${rx.find()} \${env.PATH} \${env.toMap()}"\
" \${math.PI} \${math.sqrt()} \${x.name} \${x.elements()} \${script.name} \${e.message}/0" <<'E'
val r = 1..3
val b = "ab".toBytes()
val rx = re { a+ }
val x = "<a k=\"1\"/>".parseXml()
val name = "a"
println("$name.txt $r.foo $b.foo $rx.foo $env.NO_SUCH_VAR_DOT $math.foo $x.foo $script.foo")
for (s in [{ "$r.last" }, { "$r.map" }, { "$b.size" }, { "$b.toHex" }, { "$rx.pattern" }, { "$rx.find" },
    { "$env.PATH" }, { "$env.toMap" }, { "$math.PI" }, { "$math.sqrt" }, { "$x.name" }, { "$x.elements" }, { "$script.name" }]) {
  try { println(s()) } catch (e) { println(e.message.substringAfter("member write ").substringBefore(",")) } }
try { 1 / 0 } catch (e) { try { println("$e.message") } catch (e2) { println(e2.message.substringAfter("member write ").substringBefore(",")) } }
E
# a File's method is named as a call; DSH_NOTRACE=0 keeps the trace, as unset does
t template-dot-method "\"\$f.size\" shows all of f (a File), then the text \".size\"; for the member write \${f.size()}, for"\
" the text after the value \${f}.size x.txt.bak/0" <<'E'
val f = File("x.txt")
try { println("$f.size") } catch (e) { println(e.message) }
println("$f.bak")
E
NT=0; t notrace-zero "s:1: boom   at bad s:1)   at f s:2)   at s:3/1" <<'E'
fun bad() { throw "boom" }
fun f() { bad() }
f()
E
NT=1
# the fast paths of 'in' on a list, '%', templates, '<' and string '+' answer
# and fail as the general paths do (mixed kinds, NaN, null, Doubles against Ints, fractions); traces through loops kept
t fast-in-list "[true, true, false, false, true, true, false, true, true, false, false, true, true] [E:'in' compares the"\
" text \"2\" with the number 2, E:'in' compares the text \"3\" with the number 3, false, true, E:'in' compares the text"\
" \"1/2\" with the number 0.5, E:contains() compares the text \"2\" with the number 2] [false, true, true, true, false, false]/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(",") } }
val nan = 0.0.toDouble() / 0.0.toDouble()
val xs = [1, "a", 2.0, null, true, [1], 1 / 2, nan, 4611686018427387903, "2x"]
println([1, 2, 3, 0, 4611686018427387903, "a", "b", null, true, false, nan, 0.5, [1]].map { v -> t { v in xs } })
println([t { "2" in [1, 2] }, t { 3 in ["1", "3"] }, t { 3 in ["1", "x"] }, t { 3 in ["3", 3] }, t { "1/2" in [0.5] }, t { [1, "2"].contains(2) }])
println([t { 9007199254740993 in [9007199254740992.0] }, t { 9007199254740992 in [9007199254740992.0] },
    t { 7 in [7.0] }, t { 0 in [-0.0] }, t { "x" in [nan, null] }, t { 1 in [] }])
E
t fast-ops "[1, -1, 0, E:division by zero, E:'%' takes integers (it is Kotlin's rem), E:'%' takes integers (it is Kotlin's"\
" rem), 1, 0, E:'%' needs numbers] [a7b-3c4611686018427387903, x0.5y2.5ztrue, E:1/3 is a fraction with no decimal form,"\
" E:\${nul} is null, [a: 1]] [false, true, true, true, true, E:'<' compares two numbers or two strings, E:'<' compares two"\
" numbers or two strings] [1010, E:'+' joins the text \"10\" with 7, ab7, E:'+' joins text with null, 70.51/3, ff, E:toString takes no arguments]/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(";").substringBefore(",") } }
val a = 7
val b = -3
val z = 0
val h = 1 / 2
val nul = null
println([t { a % b }, t { -a % 3 }, t { b % b }, t { a % z }, t { 7.5 % 2 }, t { h % 1 }, t { a % 2.0 }, t { -4611686018427387904 % -1 }, t { nul % 2 }])
println([t { "a${a}b${b}c${4611686018427387903}" }, t { "x${h}y${2.5}z${true}" }, t { "x${1 / 3}" }, t { "x${nul}" }, t { "${[a: 1]}" }])
println([t { a < b }, t { b <= b }, t { a > 2.5 }, t { h < a }, t { "a" < "b" }, t { a < "b" }, t { nul < a }])
val s = "10"
println([t { s + s }, t { s + a }, t { "ab" + a }, t { s + nul },
    t { a.toString() + h.toString() + (1 / 3).toString() }, t { 255.toString(16) }, t { a.toString(1, 2) }])
E
# '+' shows a number as a template does: a fraction with no decimal form is refused there too (tour "Numbers are exact")
# addAll(i, xs) checks i as add(i, x) does, a null too; drop(n) past the end at the largest Int is empty at once
t addall-null-drop-max "addAll: index null is out of range (0 to 2) [1, 2] [0, 1, 2, 4] [] [2, 3]/0" <<'E'
val xs = [1, 2]
val i = [a: 1]["b"]
try { xs.addAll(i, [3]) } catch (e) { println(e.message) }
println(xs)
xs.addAll([4])
xs.addAll(0, [0])
println(xs, [1, 2].drop(9223372036854775807), [1, 2, 3].drop(1))
E
# YAML: a single-quoted scalar with text after its closing quote is an error (it was cut there: 'O'Brien' gave O);
# a block scalar at the end of text without a line end gets none (clip and keep); |2 at the root counts from column 0
t yaml-quote-eof-root "parseYaml: line 1: text after the closing quote of a single-quoted scalar O'Brien \"hello\" \"hello"\
" world\" \"hello\\n\" \"a\" \"a\\n\\n\" [\"  first\\n  second\",\"x\"]/0" <<'E'
fun t(f) { try { return f() } catch (e) { return e.message.substringBefore(";") } }
println(t { "name: 'O'Brien'".parseYaml() }, "name: 'O''Brien' # c".parseYaml()["name"])
println("x: |\n  hello".parseYaml()["x"].toJson(), "x: >\n  hello\n  world".parseYaml()["x"].toJson(), "x: |\n  hello\n".parseYaml()["x"].toJson())
println("x: |+\n  a".parseYaml()["x"].toJson(), "x: |+\n  a\n\n".parseYaml()["x"].toJson())
println(["  first\n  second", "x"].toYamlAll().parseYamlAll().toJson())
E
# a json { } number that no dialectsh number keeps is the error parseJson gives, not null
t json-block-inexact "the number 123456789012.123456789 cannot be kept exactly [x: 1.5, y: 9007199254740993]/0" <<'E'
try { println(json { {"price": 123456789012.123456789} }) } catch (e) { println(e.message.substringBefore(" (")) }
println(json { {"x": 1.5, "y": 9007199254740993.0} })
E
# decimal(n, mode) on a Double whose shortest text has many digits (it was "too many digits to round exactly")
t decimal-mode-double "0 0 0.01 0.01 -0.01 0 2.68 2.67 0.12 0.13 123.456/0" <<'E'
val x = (1 / 3000).toDouble()
println(x.decimal(2), x.decimal(2, "half-even"), x.decimal(2, "up"), x.decimal(2, "ceiling"), (-x).decimal(2, "floor"), (-x).decimal(2, "down"))
val y = 2.675.toDouble()
println(y.decimal(2, "half-even"), y.decimal(2, "down"), 0.125.toDouble().decimal(2, "half-even"),
    0.1250000000000001.toDouble().decimal(2, "half-even"), 123.456789012345.toDouble().decimal(3, "floor"))
E
t join-fraction "E:1/3 is a fraction with no decimal form E:2/3 is a fraction with no decimal form r: 0.25 2 1/3/0" <<'E'
fun t(f) { try { return f().toString() } catch (e) { return "E:" + e.message.substringBefore(",") } }
val x = 1 / 3
val s = "a"
var u = "q"
println(t { "result: " + x }, t { u += 2 / 3; u }, "r: " + 1 / 4 + " " + 2 + " " + x.toString())
E
tt fast-in-trace "1 s:1: 'in' compares the text \"3\" with the number 3, which differ in dialectsh script (text is not read"\
" as a number); for the number write s.toInt() or s.toRational(), for the text s == \"3\"   at look s:1)   at walk s:3)   at s:5/1" <<'E'
fun look(xs, i) { return i in xs }
fun rem(a, b) { return a % b }
fun walk(xs) { var c = 0; for (i in 0 until 5) { if (look(xs, i)) c = c + rem(10, 4 - i) }; return c }
println(walk([1, 2]))
println(walk(["9", "3"]))
E
tt fast-mod-trace "s:2: division by zero   at rem s:2)   at walk s:3)   at s:4/1" <<'E'
fun look(xs, i) { return i in xs }
fun rem(a, b) { return a % b }
fun walk(xs) { var c = 0; for (i in 0 until 5) { if (look(xs, i)) c = c + rem(10, 4 - i) }; return c }
println(walk([4]))
E
tt fast-tcat-trace "s:1: \${x} is null, and a template does not turn null into the text null; if nothing is meant write \${x"\
" ?: \"\"}, to show the word \${x.toString()}   at show s:1)   at s:2/1" <<'E'
fun show(x) = "<$x>"
for (v in [1, "a", null]) show(v)
E

# trusted too: the text builders are capped as repeat is (64 MiB, spec/16 §1), the size kept as the text grows, so one value
# shown many times (a list of one long string, YAML aliases) is refused before its text is built.

t builders-cap 'joinToString-capped joinToString-capped toString-capped toString-capped toString-capped toString-capped'\
' toJson-capped toJson-capped toJson-capped toJson-capped toToml-capped toIni-capped text-capped/0' <<'E'
val big = "x".repeat(67108860)
val l = [big, big]
val m = [a: big, b: big]
fun t(f: () -> Any) {
  try { f(); println("made") } catch (e) {
    println(e.message.replace(re { ^.*?:\d+: }, "").replace(re { : the result would be longer than \d+ bytes$ }, "-capped"))
  }
}
t { l.joinToString("") }
t { l.asSequence().joinToString("") }
t { "$l" }
t { l.toString() }
t { [[l]].toString() }
t { m.toString() }
t { l.toJson() }
t { l.toJson(indent = 2) }
t { m.toJson() }
t { [big, ""].toJson() }
t { [a: l].toToml() }
t { [s: m].toIni() }
t { XmlNode("a", null, l).text }
E
# the probe's alias bomb: 900 nodes of YAML, 90 MB of text
t builders-cap-yaml 'toJson-capped toJson-capped toString-capped 3000000 30/0' <<'E'
fun t(f: () -> Any) {
  try { f(); println("made") } catch (e) {
    println(e.message.replace(re { ^.*?:\d+: }, "").replace(re { : the result would be longer than \d+ bytes$ }, "-capped"))
  }
}
val s0 = "y".repeat(100000)
val d = ("s0: &s0 $s0\ns1: &s1 [" + (1..30).map { "*s0" }.joinToString(",") + "]\ns2: [" + (1..30).map { "*s1" }.joinToString(",") + "]\n").parseYaml()
t { d.toJson() }
t { d.toJson(indent = 1) }
t { "$d" }
println(d["s1"].joinToString("").length, d["s2"].size)
E
# the writers whose text is slow to make at 64 MiB (toYaml, toXml) run with the cap lowered to 1 MiB: a copy of the
# library with MAXSTR changed, which a development build reads (DSH_LIB); a release build reads its own, and skips this
L0=$DSH_LIB L=${DSH_LIB:-$H/lib}
if [ -f "$L/rt/dshcore.lua" ]; then mkdir lowlib; cp -r "$L"/. lowlib/; sed -i 's/^local MAXSTR = 1 << 26 /local MAXSTR = 1 << 20 /' lowlib/rt/dshcore.lua; fi
echo 'try { "x".repeat(1048577); println("long") } catch (e) { println("low") }' > low.dsh
if [ "$(DSH_LIB=$T/lowlib DSH_NOCACHE=1 timeout 15 "$D" low.dsh 2>/dev/null)" = low ]; then export DSH_LIB=$T/lowlib DSH_NOCACHE=1
t builders-cap-low 'toYaml-capped toYaml-capped made toYamlAll-capped toXml-capped toXml-capped toJson-capped'\
' toString-capped joinToString-capped made made/0' <<'E'
fun t(f: () -> Any) {
  try { f(); println("made") } catch (e) {
    println(e.message.replace(re { ^.*?:\d+: }, "").replace(re { : the result would be longer than \d+ bytes$ }, "-capped"))
  }
}
val big = "x".repeat(600000)
val l = [big, big]
t { l.toYaml() }
t { [l].toYamlAll() }
t { [[big]].toYamlAll() }
t { [[big], [big]].toYamlAll() }
t { XmlNode("a", null, l).toXml() }
t { XmlNode("a", null, [XmlNode("b", null, l)]).toXml(indent = 2) }
t { (1..2000).map { "x".repeat(1000) }.toJson() }
t { (1..2000).map { [it, "x".repeat(1000)] }.toString() }
t { (1..2000).map { "x".repeat(1000) }.asSequence().joinToString() }
t { (1..1000).map { "x".repeat(1000) }.joinToString() }
t { (1..1000).map { "x".repeat(1000) }.toJson(indent = 2) }
E
unset DSH_NOCACHE; if [ -n "$L0" ]; then DSH_LIB=$L0; else unset DSH_LIB; fi; else echo "skip builders-cap-low (the library is built in)"; fi
# a misspelt name or member: the closest one is offered (compile time and run time)
t did-you-mean-name "s:2:9: unknown name 'cuont'; did you mean 'count'? [D5]/2" <<'E'
val count = 3
println(cuont)
E
t did-you-mean-method "s:1:15: a string has no method 'uppercse'; did you mean 'uppercase'? [D22]/2" <<'E'
println("abc".uppercse())
E
t did-you-mean-runtime "s:2: a list has no method 'fliter'; did you mean 'filter'?/1" <<'E'
val xs = [1, 2]
xs.fliter { it > 1 }
E
t substring-type "s:1: substring takes integer positions (start, end), not a string/1" <<'E'
println("abc".substring("a"))
E

t fty-result "s:2: val f is declared () -> Int, but it gave a string, not Int/1" <<'E'
val f: () -> Int = { "s" }
println(f())
E
t fty-property-set "s:4: property f of P is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
data class P(var f: (Int) -> Int)
val p = P({ it })
p.f = { "bad" }
println(p.f(2))
E
t fty-property-copy "s:2: property f of P is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
data class P(val f: (Int) -> Int)
println(P({ it }).copy(f = { "bad" }).f(2))
E
t fty-list "s:2: element 0 of val fs is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
val fs: List<(Int) -> Int> = [{ "bad" }]
println(fs[0](4))
E
t fty-map "s:2: the value of key a of val fs is declared (Int) -> Int, but it gave a string, not Int/1" <<'E'
val fs: Map<String, (Int) -> Int> = [a: { "bad" }]
println(fs["a"](4))
E
t fty-shared "true true null true/0" <<'E'
val raw = [[a: { it + 1 }]]
val fs: List<Map<String, (Int) -> Unit>> = raw
val first = fs[0]["a"]
fun read(xs: List<Map<String, (Int) -> Unit>>) = xs[0]["a"]
println(fs === raw, read(raw) === first, raw[0]["a"](2))
val bad = [{ "x" }, 1]
val original = bad[0]
try { val typed: List<() -> Int> = bad } catch (e) { println(original === bad[0]) }
E
t fty-alternating "true 3 checked/0" <<'E'
val rules = [{ it + 1 }, { "bad" }]
fun accept(xs: List<(Int) -> Number>) = xs.size
fun count(xs: List<(Int) -> Int>) = xs.size
accept(rules)
count(rules)
val first = rules[0]
for (i in 1..1000) { accept(rules); count(rules) }
println(first === rules[0], rules[0](2))
try { println(rules[1](2)) } catch (e) { println("checked") }
E
t fty-collections-in-call "null null/0" <<'E'
val apply: (List<(Int) -> Unit>) -> Unit = { println(it[0](1)) }
apply([{ it }])
val give: () -> Map<String, () -> Unit> = { [f: { 1 }] }
println(give()["f"]())
E
t fty-arg "2 s:3: val g is declared (Int) -> Int, and its argument 1 is a string, not Int/1" <<'E'
val g: (x: Int) -> Int = { it }
println(g(2))
println(g("s"))
E
t fty-unit-nullable "null null 3/0" <<'E'
val h: (Int, String) -> Unit = { a, b -> [a, b] }
println(h(1, "a"))
val n: (() -> Int)? = null
println(n)
fun ap(k: (List<Int>) -> Int, v: List<Int>): Int = k(v)
println(ap({ it.sum() }, [1, 2]))
E
t fty-receiver "s:1:10: a function type with a receiver (String.() -> R) is not in dialectsh script: take the receiver as the"\
" first parameter, (String) -> R, and call it as f(x) [D5]/2" <<'E'
fun f(g: String.() -> Unit) {}
E
t generic-ge "[1] [a: [1]]/0" <<'E'
val x: List<Int>=[1]; val y: Map<String,List<Int>>=[a:[1]]
println(x, y)
E
t let-extra "s:1: let takes one argument, not 2/1" <<'E'
println(1.let({ it }, 2))
E
t restep "[0] [10, 9, 8, 7, 6, 5, 4, 3, 2] [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]/0" <<'E'
println((0..1 step 2 step 1).toList(), (10 downTo 1 step 4 step 1).toList(), (0 until 10 step 3 step 1).toList())
E
t empty-sep '["","a",""] ["","abc"] -a-b- -ab/0' <<'E'
println("a".split("").toJson(), "abc".split("", 2).toJson(), "ab".replace("", "-"), "ab".replaceFirst("", "-"))
E
t pair-associate "s:1:28: dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b] (associate { [it, f(it)] }) [D12]/2" <<'E'
println([1].associate { it to it })
E
t receiver-scope "s:1:4: dialectsh script has no receiver scopes (.apply { … } with this as the value): write .also {"\
" it.add(1) }, naming the value it [D5]/2" <<'E'
[].apply { add(1) }
E
t date-checked "2024-02-29 bad bad bad bad bad bad 2000-01-01T00:00:00Z/0" <<'E'
for (t in ["2024-02-29", "2026-02-30", "2023-02-29", "2026-01-01T00:00:0012Z",
    "2026-01-01T00:00:00.1234567891Z", "2026-01-01T00:00:60Z", "2026-04-31T00:00:00Z", "2000-01-01t00:00:00z"]) {
  try { println(DateTime(t)) } catch (e: Error) { println("bad") } }
E
t toml-checked "parseToml: line 1: bad time '00:00:00..' parseToml: line 1: bad date-time '2026-02-30' parseToml: line 2:"\
" key a is an inline table ({ … }), which is complete where it is written 946684800/0" <<'E'
for (s in ["x=00:00:00..", "x=2026-02-30", "a={}\na.x=1"]) { try { println(s.parseToml()) } catch (e: Error) { println(e.message) } }
println("x=2000-01-01T00:00:00z".parseToml().x.toEpoch())
E
t toml-write-ctl 'x = "\b" true x = "a\r\nb" true x = "\u0001" true/0' <<'E'
for (v in ["\b", "a\r\nb", "\u0001"]) { val t = [x: v].toToml(); print(t); println(t.parseToml().x == v) }
E
t xml-root "r s:2: the document's root element is <r>, not <q>: doc.r is it/1" <<'E'
println("<r/>".parseXml().r.name)
println("<r/>".parseXml().q)
E
t groovy-hints2 "toRational() (exact), or toDouble() toIntOrNull() != null associate { [key, value] } (a two-element list for each element)/0" <<'E'
fun g(x) = x
for (b in [{ g("1").toBigDecimal() }, { g("1").isInteger() }, { g([1]).collectEntries { ["a", 2] } }]) { try { b() } catch (e) { println(e.message.substringAfter("says ")) } }
E
t table-eq-keys "1 1 1 2 2 1 1/0" <<'E'
println(Table.of([[k: [1]]]).join(Table.of([[k: [1.toDouble()]]]), "k").size)
println(Table.of([[k: [a: 1, b: 2]]]).join(Table.of([[k: [b: 2, a: 1]]]), "k").size)
println(Table.of([[k: 1], [k: 1.toDouble()]]).distinct().size)
println(Table.of([[a: "", b: "\u0000string:"], [a: "\u0000string:", b: ""]]).distinct().size)
println(Table.of([[a: 0.toDouble() / 0.toDouble()], [a: 0.toDouble() / 0.toDouble()]]).distinct().size)
println(Table.of([[a: DateTime("1970-01-01T00:00:00Z")], [a: DateTime("1970-01-01T01:00:00+01:00")]]).distinct().size)
println(Table.of([[a: [x: 1, y: 2]], [a: [y: 2, x: 1]]]).distinct().size)
E
t sql-any-kinds '[{"x":0.5,"ty":"real"},{"x":9007199254740993,"ty":"integer"}] [{"x":1,"ty":"integer"},{"x":"1","ty":"text"}]/0' <<'E'
println(sql(a = Table.of([[x: 0.5], [x: 9007199254740993]])) { select x, typeof(x) as ty from a }.toList().toJson())
println(sql(a = Table.of([[x: 1], [x: "1"]])) { select x, typeof(x) as ty from a }.toList().toJson())
E
# s.toAscii(): the table of iconv //TRANSLIT (core/translit.c), the same in every locale; repl for what has no ASCII
# form (CJK, emoji, a stray byte), "" drops it; a non-string repl is refused
tb to-ascii 'cafe naive AEroskobing strasse Lodz 1/2 EUR "q" Omega Privet (TM) (1) != m^2 uA|cafe ?? ?|cafe |x_y_|ok|1 1/2'\
' x1/2 2 3/4kg toAscii needs a string, not an integer/0' <<'E'
val s = "café naïve Ærøskøbing straße Łódź ½ € “q” Ωmega Привет ™ ① ≠ ㎡ ㎂"
println(s.toAscii() + "|" + "cafe\u0301 日本 😀".toAscii() + "|" + "café 日本".toAscii("") + "|" + "x\u4e00y😀".toAscii("_") + "|" + (if ("plain".toAscii() == "plain") "ok" else "bad") + "|" + "1½ x½ 2¾kg".toAscii())
try { "é".toAscii(1) } catch (e) { println(e.message) }
E
# name resolution without a network: localhost from /etc/hosts through the C library (a static musl build has musl's
# own resolver), by http (curl's resolver thread) and bash's /dev/tcp. Port 1 is closed or answers: either way the
# name resolved; a name that does not resolve is "Could not resolve host" and "/dev/tcp/...: Invalid argument"
if grep -Eq '^[[:space:]]*(127\.0\.0\.1|::1)[[:space:]](.*[[:space:]])?localhost([[:space:]]|$)' /etc/hosts 2>/dev/null; then
t resolve-localhost-http "resolved/0" <<'E'
val m = try { http.get("http://localhost:1/", timeout = 10, expectSuccess = false); "answered" } catch (e) { e.message }
println(if (m.contains("resolve")) "not resolved: ${m}" else "resolved")
E
got=$(timeout 15 "$D" --dialect bash -c 'exec 3<>/dev/tcp/localhost/1' </dev/null 2>&1)
case $got in *"Invalid argument"*) echo "BAD resolve-localhost-tcp: $got" | tr '\n' ' '; echo; bad=1;; *) echo "ok resolve-localhost-tcp";; esac
else echo "skip resolve-localhost (no localhost line in /etc/hosts)"; fi

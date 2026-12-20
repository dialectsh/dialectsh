# SPDX-License-Identifier: MIT

# Unicode case as Kotlin (full mappings, final sigma); a stray byte stays; the D2 character is whole
t case-unicode "über straße é|ÜBER STRASSE É|SS FI ʼN|οδος σας σ ασ'β|2|ABCxyz/0" <<'E'
println("ÜBER Straße É".lowercase() + "|" + "über straße é".uppercase() + "|" + "ß ﬁ ŉ".uppercase() + "|" + "ΟΔΟΣ ΣΑΣ Σ ΑΣ'Β".lowercase() + "|" + "İ".lowercase().length + "|" + "abc".uppercase() + "XyZ".lowercase())
E
t case-stray "[97, 255, 195, 169, 195] [65, 255, 195, 137, 195]/0" <<'E'
val s = run { printf "a\\377é\\303" }.text()
println(s.bytes(), s.uppercase().bytes())
E
t case-count "[über: 3]/0" <<'E'
println(["über", "Über", "ÜBER"].groupBy { it.lowercase() }.mapValues { k, v -> v.size })
E
t d2-utf8 "s:1:13: unexpected character 'Ä': names are ASCII letters, digits and _; write text in quotes (a map key as [\"Ä\": …]) [D2]/2" <<'E'
val fold = [Ä: "ä"]
E
# format refuses text for a number directive; Kotlin's whitespace in trim/isBlank; 1 vs "1" map keys; JSON past a Double
t format-text-num "s:1: format: value 1 is a string; %d needs a number: convert it first (x.toInt(), x.toRational(), x.toDouble())/1" <<'E'
println("%d".format(" 7 "))
E
t format-text-s "a|    3|x/0" <<'E'
println("%s|%5s|%s".format("a", 3, "x"))
E
t trim-unicode "1 true x 1 0 2 true false/0" <<'E'
println(" x ".trim().length, " 　".isBlank(), " x ".trim(), "x ".trimEnd().length, "  ".trimStart().length, "\u0085x".trim().length, " ".isNullOrBlank(), " é".isBlank())
E
t map-twin-num "warn null false s:3: the map has the key \"1\" (text), not 1 (a number); look it up as k.toString()/1" <<'E'
val codes = "{\"0\": \"ok\", \"1\": \"warn\"}".parseJson()
println(codes["1"], codes[2], codes.containsKey(5))
println(codes[1])
E
t map-twin-text "a 0 s:3: the map has the key 1 (a number), not \"1\" (text); look it up as k.toInt()/1" <<'E'
val m = [1: "a"]
println(m[1], m.getOrDefault("x", 0))
println("1" in m)
E
t json-past-double "s:1: parseJson: line 1, column 2: the number 1e400 is past the range of a Double (about 1.8e308); it would be Infinity/1" <<'E'
println("[1e400]".parseJson())
E
t json-block-past-double "s:1:22: the number 2e999 is past the range of a Double (about 1.8e308) [J2]/2" <<'E'
println(json { [2e999] })
E
t json-block-dollar "s:2:25: a JSON value expected; a dialectsh script value goes in as \${name} [J2]/2" <<'E'
val name = "x"
println(json { {"name": $name} })
E
t js-arrow "s:1:13: dialectsh script has no '=>': a lambda is { x -> x * 2 }, a function fun f(x) = x * 2 [D2]/2" <<'E'
val f = (x) => x * 2
E
t js-let "s:1:1: dialectsh script has no 'let': write val x = … (var when it changes) [D2]/2" <<'E'
let x = 1
E
t js-function "s:1:1: dialectsh script has no 'function': write fun f(…) { … } [D2]/2" <<'E'
function f() {}
E
t js-nullish "s:2:11: dialectsh script writes '??' as '?:': x ?: default [D2]/2" <<'E'
val x = null
println(x ?? 1)
E
t js-names "s:2: a list has no method 'push'; dialectsh script says add(x)/1" <<'E'
val l = [1]
l.push(2)
E
t js-parseint "s:1:9: unknown name 'parseInt'; write s.toInt() (digits and a sign only) [D5]/2" <<'E'
println(parseInt("1"))
E
t env-fraction "s:1: 2.5 has a fraction part, so it is not an environment value (an exact number, as '/' gives, is not"\
" turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an"\
" integer a.floorDiv(b) or x.roundToInt()/1" <<'E'
env.X = 2.5
E
# ranges hold integers; a collection changing size in its own loop; format's extra values; hints
t range-in-int "true true false false true/0" <<'E'
println(30 in 0..50, 2.0 in 0..5, null in 1..3, 7 in 0..10 step 2, (0..2000000000).contains(5))
E
t range-in-fraction "s:3: 'in' a range: 3000/97 is not an integer, and a range holds integers only; compare the bounds (x >="\
" a && x <= b), or round first: x.roundToInt()/1" <<'E'
val p = 3000/97
val r = when (p) {
  in 0..49 -> "ok"
  else -> "crit"
}
E
t range-in-text "s:1: 'in' a range: a range holds integers, not a string; read the number first: x.toInt()/1" <<'E'
println("1500" in 1000..60000)
E
t range-contains-double "s:1: 'in' a range: 30.5 is not an integer, and a range holds integers only; compare the bounds (x"\
" >= a && x <= b), or round first: x.roundToInt()/1" <<'E'
println((0..50).contains(30.5.toDouble()))
E
t loop-list-shrinks "[2, 3] [9, 3] s:5: the list changed size inside a loop over it, so an element would be skipped or seen"\
" twice (Kotlin throws); loop over a copy: for (x in l.toList())/1" <<'E'
val l = [2, 2, 3]
for (x in l) { if (x == 2) { l.remove(x); break } }
for (x in l) l[0] = 9
println(l.toList().let { [2, 3] }, l)
for (x in l) { if (x == 9) l.remove(x) }
E
t loop-map-shrinks "[a: 2, b: 3] s:4: the map changed size inside a loop over it, so an element would be skipped or seen"\
" twice (Kotlin throws); loop over a copy: for (k in m.keys)/1" <<'E'
val m = [a: 1, b: 2]
m.forEach { k, v -> m[k] = v + 1 }
println(m)
for ((k, v) in m) { if (k == "a") m.remove(k) }
E
t loop-size-restored "true true true true true [A: 1, B: 2]/0" <<'E'
val m = [a: 1, b: 2]
try { for ((k, v) in m) { m.remove(k); m[k.uppercase()] = v } } catch (e) { println(e.message.contains("changed size")) }
try { for (e in m) { m.remove(e.key); m[e.key] = e.value } } catch (e) { println(e.message.contains("changed size")) }
try { m.forEach { k, v -> m.remove(k); m[k] = v } } catch (e) { println(e.message.contains("changed size")) }
val l = [1, 2]
try { l.forEach { l.remove(it); l.add(it) } } catch (e) { println(e.message.contains("changed size")) }
try { for (x in l) { l.clear(); l.addAll([1, 2]) } } catch (e) { println(e.message.contains("changed size")) }
val copy = [a: 1, b: 2]
for (k in copy.keys) { val v = copy.remove(k); copy[k.uppercase()] = v }
println(copy)
E
t foreach-grows "s:2: the list changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin"\
" throws); loop over a copy: l.toList().forEach { }/1" <<'E'
val l = [1]
l.forEach { l.add(it) }
E
t format-extra "s:1: format: 2 values for 1 directive; the rest would be dropped/1" <<'E'
println("%d items".format(1, 2))
E
t format-null "s:1: format: value 1 is null; %f needs a number/1" <<'E'
println("%5.1f".format(null))
E
t perl-hints "s:1:9: unknown name 'sprintf'; write \"%-20s %5d\".format(a, b) [D5]/2" <<'E'
println(sprintf("%d", 1))
E
# '_' discards; Lua-only and Go directives refused with hints; hints for durations, bitwise, split()
t discard "5 x y 1 3/0" <<'E'
val (a, _) = [1, 2]
val (b, _) = [3, 4]
for ((_, v) in [x: 5]) println(v)
[1].forEach { _ -> println("x") }
[2].forEachIndexed { _, _ -> println("y") }
println(a, b)
E
t discard-read "s:2:9: '_' discards a value and cannot be read; give it a name [D5]/2" <<'E'
val (a, _) = [1, 2]
println(_)
E
t format-q "s:1: format: '%q' is not a directive (Lua's quoting; for quoted text write x.toJson())/1" <<'E'
println("%q".format("a\nb"))
E
t format-i "s:1: format: '%i' is not a directive (write %d)/1" <<'E'
println("%i".format(1))
E
t format-v "s:1: format: '%+v' is not a directive (%s %d %f %x %5.2f %,d …; %% for a percent sign); %s shows any value/1" <<'E'
println("%+v".format(1))
E
t format-positional "s:1: format: positional directives (%1\$s) are not supported; give the values in order/1" <<'E'
println('%2$s %1$s'.format(1, 2))
E
t go-duration "s:1:13: a number cannot be followed by a letter; durations are numbers of seconds: 1.5, not 1500ms [D2]/2" <<'E'
val t = 1500ms
E
t go-bitwise "s:1:11: write && and || (and ! for not) for Booleans; dialectsh script has no bitwise operators [D2]/2" <<'E'
println(1 and 3)
E
t go-binary "s:2:10: a number cannot be followed by a letter; dialectsh script has no binary or octal literals (hex is 0x1F) [D2]/2" <<'E'
println(0x1F)
val b = 0b101
E
t split-none "s:1: split needs a separator; for runs of whitespace: s.trim().split(re { \\s+ })/1" <<'E'
println("a  b".split())
E
# Java and Kotlin syntax hints and collection operations.
t kt-destr-record "1 2 7 11 a=1 b=2 b 2 7 s:11: cannot take 3 values from a P, which has 2 fields/1" <<'E'
data class P(val x, val y)
val (x, y) = P(1, 2)
println(x, y)
for ((a, b) in [P(3, 4), P(5, 6)]) println(a + b)
val m = [b: 2, a: 1]
for ((k, v) in m.entries.sortedBy { it.key }) println("$k=$v")
val (k1, v1) = m.entries[0]
println(k1, v1)
val (q) = P(7, 8)
println(q)
val (a1, a2, a3) = P(1, 2)
E
t kt-destr-map "s:1: a for loop with 2 names needs a list, an entry or a data class value, not a map; a map's keys and"\
" values: for ((k, v) in m), or e.key and e.value of an entry/1" <<'E'
for ((k, v) in [[a: 1]]) println(k)
E
t kt-default-earlier "3 6 10 3 P(x=2, y=4) P(x=2, y=1)/0" <<'E'
val x = 10
fun f(a, b = a * 2) = a + b
fun g(x = x) = x
data class P(val x, val y = x * 2)
println(f(1), f(1, 5), g(), g(3), P(2), P(2, 1))
E
t kt-default-later "s:2:11: 'b' is a later parameter; a default sees only the parameters before it (as in Kotlin): put b first [D5]/2" <<'E'
val b = 5
fun h(a = b, b = 1) = a
E
t kt-entry-set "s:2: an entry is a copy: setting its value would not change the map (Kotlin's MutableEntry writes through); write m[e.key] = …/1" <<'E'
val m = [a: 1, b: 2]
m.entries.forEach { it.value = it.value * 10 }
E
t kt-sublist-copy "s:2:18: subList(a, b) gives a new list, so .clear() would change only that copy (in Kotlin it is a view of"\
" the list); change the list itself: xs.removeAt(i), xs[i] = …, or make a new one: xs.take(a) + xs.drop(b) [D31]/2" <<'E'
val xs = [1, 2, 3, 4]
xs.subList(0, 2).clear()
E
t kt-keys-copy "s:2:8: .keys gives a new list, so .remove() would change only that copy, not the map (in Kotlin it is a view"\
" of the map); change the map: m.remove(k) [D31]/2" <<'E'
val m = [a: 1]
m.keys.remove("a")
E
t kt-view-read "[1, 3] true/0" <<'E'
val xs = [3, 1]
println(xs.subList(0, 2).sorted(), [a: 1].keys.toList().add(2))
E
t kt-char-plus "s:1:9: 'a' is a one-character string, not a Char: dialectsh script has no Char type, so 'a' + n would join the"\
" text; for a shifted letter look it up: val abc = \"abcdefghijklmnopqrstuvwxyz\"; abc[(abc.indexOf(c) + n) % 26] [D2]/2" <<'E'
println('a' + 1)
E
t kt-char-join "ab1 ab/0" <<'E'
println('ab' + 1, 'a' + 'b')
E
t kt-char-code "s:1: a string has no property 'code'; dialectsh script says c.bytes() for the UTF-8 bytes (an ASCII"\
" character's code: c.bytes()[0]), and \"%c\".format(n) for the character of a code (dialectsh script has no Char type: a"\
" character is a one-character string)/1" <<'E'
println("a".code)
E
t kt-isdigit "s:1:13: a string has no method 'isDigit'; dialectsh script says c.matches(re { [0-9] }) [D22]/2" <<'E'
println("7".isDigit())
E
t kt-equals "s:2: P has no method 'equals'; dialectsh script says a == b (data class values compare by their fields)/1" <<'E'
data class P(val x)
println(P(1).equals(P(1)))
E
t fmt-c-utf8 "é b € [  a][é  ] a| é/0" <<'E'
println("%c".format(233), "%c".format(98), "%c".format(8364), "[%3c][%-3c]".format(97, 233), "%c|%2c".format("a", "é"))
E
t fmt-c-bad "s:1: format: %c needs a Unicode code point (0 to 0x10FFFF, not a surrogate), not 55296/1" <<'E'
println("%c".format(0xD800))
E
t fmt-c-str "s:1: format: %c takes one character or a code point, not a string of 2 characters/1" <<'E'
println("%c".format("ab"))
E
t kt-is-double "int exact double false false s:3: 2.5 is an exact number (a Rational: decimal literals and '/' are exact),"\
" not a Double, so 'is Double' would be false; test 'is Rational', or 'is Number' for any number (a Double comes from"\
" toDouble() and math functions)/1" <<'E'
fun kind(v) = when (v) { is Int -> "int"; is Rational -> "exact"; is Double -> "double"; else -> "other" }
println(kind(2), kind(2.5), kind(2.5.toDouble()), 3 is Double, "x" is Double)
println(2.5 is Double)
E
t kt-thrown-line "boom s:1: a string has no property 'line'; if this is a caught value: what a script throws (throw \"x\")"\
" is caught as it is, and only an error dialectsh raises is a record with message, file, line and kind (e.message works on a thrown string too)/1" <<'E'
try { throw "boom" } catch (e) { println(e.message); println(e.line) }
E
t kt-distinct-mixed "s:1: distinct() compares the text \"1\" with the number 1, which differ in dialectsh script (text is"\
" not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"1\"/1" <<'E'
println([1, 1.0, "1"].distinct())
E
t kt-shl "s:1:11: dialectsh script has no bitwise operators (shl); for powers of two write x * pow(2, n) [D2]/2" <<'E'
println(1 shl 3)
E
t kt-fnref "s:2:17: dialectsh script has no function references (::f): pass a lambda, { f(it) }, or a stored one: val g = { x -> … } [D2]/2" <<'E'
fun dbl(x) = x * 2
println([1].map(::dbl))
E
t kt-lazy "s:1:7: dialectsh script has no delegated properties (by lazy): a val is computed once where it stands; a value made"\
" on first use is a fun, or a var that starts null [D2]/2" <<'E'
val z by lazy { 1 }
E
# Python and bash syntax hints.
t py-floordiv "s:1:15: '//' starts a comment in dialectsh script, so this line would end before it; for integer division write"\
" a div b (x = x div 2 for //=; a.floorDiv(b) rounds down); for a comment here put two blanks before '//' [D2]/2" <<'E'
val pages = 7 // 2
E
t py-floordiv-eq "s:2:3: '//' starts a comment in dialectsh script, so this line would end before it; for integer division"\
" write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down) [D2]/2" <<'E'
var x = 9
x //= 2
E
t py-floordiv-index "s:2:20: '//' starts a comment in dialectsh script, so this line would end before it; for integer division"\
" write a div b (x = x div 2 for //=; a.floorDiv(b) rounds down); a comment here goes in /* … */ or on a line of its own [D2]/2" <<'E'
val xs = [1, 2, 3]
println(xs[xs.size // 2])
E
t comment-after-code "5 3/0" <<'E'
val t = 5 // seconds
val u = 3 // see http://x.org, then more
println(t, u) // done
E
# the rule stays (spec/10); a comment that looks like a divisor passes with two blanks
t comment-divisor-like "1 2/0" <<'E'
val x = 1  // ok - maybe
val y = 2  // (todo: check)
println(x, y)
E
t sh-dsh-name "s:2:26: \$dir in sh { } is sh's variable (unset unless the environment has it), not the script's dir, which goes"\
" in by name: sh(dir = dir) { … \"\$dir\" … } [E25]/2" <<'E'
val dir = "/tmp/x"
sh { echo "would delete: $dir/tmp" }
E
t sh-own-names "a b \$d \$d 2/0" <<'E'
val f = 1
val d = 1
val y = 0
sh { for f in a b; do echo $f; done }
sh { echo '$d' "\$d" }
sh(f + 1) {{ y=$1; echo "${y}" }}
E
# probe 2: a quoted here-document expands nothing, so its $name is no use of the script's name; an unquoted one is
t sh-heredoc-quoted "st=\$st x q \$st \$st \$st plain/0" <<'E'
val st = "outer"
sh {{
cat <<'EOF'
st=$st x
EOF
cat <<-"EOF"
	q $st
	EOF
cat <<\EOF
$st
EOF
cat <<'EOF'; cat <<EOF2
$st
EOF
plain
EOF2
}}
E
t sh-heredoc-plain "s:6:7: \$st in sh { } is sh's variable (unset unless the environment has it), not the script's st, which"\
" goes in by name: sh(st = st) { … \"\$st\" … } [E25]/2" <<'E'
val st = "outer"
sh {{
cat <<'EOF'
x
EOF
echo "$st"
}}
E
t sh-heredoc-body "s:7:7: \$st in sh { } is sh's variable (unset unless the environment has it), not the script's st, which"\
" goes in by name: sh(st = st) { … \"\$st\" … } [E25]/2" <<'E'
val st = "outer"
sh {{
cat <<'EOF'
x
EOF
cat <<EOF
don't $st
EOF
}}
E
t line-plus "s:2:3: a line that starts with '+' is a new statement (as in Kotlin), so the line above ends before it: put the"\
" '+' at the end of the line above; a value on its own line is (+x) [D2]/2" <<'E'
val msg = "disk at "
  + "90%"
E
t line-minus-ok "-2 -1/0" <<'E'
val f = { x -> -x }
val y = -1
println(f(2), y)
E
t double-key "1 yes s:7: a map key cannot be the Double 0.5: it has a fraction part, and an equal exact number (the literal"\
" 0.5) would be another key; make it exact: x.decimal(n), or a string key: x.toString()/1" <<'E'
val j = "{\"ratio\": 0.5, \"n\": 3.0}".parseJson()
val seen = [:]
seen[j.n] = 1
println(seen[3])
seen[j.ratio.decimal(2)] = "yes"
println(seen[0.5])
seen[j.ratio.toDouble()] = "yes"
E
t glob-value-literal "1 1 1/0" <<'E'
run { mkdir -p "g/a[1]" g/a1 "g/s*r" }
run { touch "g/a[1]/mine.txt" g/a1/other.txt "g/s*r/x.txt" }
val d = "g/a[1]"
val s = "g/s*r"
val pat = "g/a?/*.txt"
println(glob("$d/*.txt").size, glob("${s}/*.txt").size, glob(pat).size)
E
t json-not-utf8 "{\"line\":\"é\"} s:3: toJson: the text \"caf\\xE9…\" is not UTF-8 (byte 4), and JSON text must be; convert"\
" it first: run { iconv -f latin1 -t utf-8 }.input(…)/1" <<'E'
val t = run { printf 'caf\351 x' }.text()
println([line: "é"].toJson())
println([line: t].toJson())
E
t count-value "2 s:3: count needs a function { … }: for how many are 2 write count { it == 2 }/1" <<'E'
val xs = [1, 2, 2]
println(xs.count { it == 2 })
println(xs.count(2))
E
t py-dict-literal "s:1:10: a map is written [a: 1] or [\"a b\": 1] in dialectsh script; { … } is a lambda [D2]/2" <<'E'
val m = {"a": 1}
E
t typed-lambda "3/0" <<'E'
val g = { a: Int, b: Int -> a + b }
println(g(1, 2))
E
t py-ceil "s:1:9: unknown name 'ceil'; write math.ceil(x) (exact for an exact number); x.roundToInt(\"ceiling\") gives an Int [D5]/2" <<'E'
println(ceil(2.5))
E

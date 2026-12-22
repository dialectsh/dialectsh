# SPDX-License-Identifier: MIT

# Kotlin's (Java's) %.Nf rounds half up on the shortest decimal of a Double; a Double becomes exact by decimal(n)
t exact-round "7.3 0.13 0.13 2.68 0.13 3 -2 -3 a number has no method 'toRational'; dialectsh script says x.decimal(n): a"\
" Double rounded to n places, exact true/0" <<'E'
println("%.1f".format(7.25), "%.2f".format(0.125), "%.2f".format(0.125.toDouble()), "%.2f".format(2.675.toDouble()), 0.125.toDouble().decimal(2))
println(2.5.roundToInt(), (-2.5).roundToInt(), (-2.5).decimal(0))
val o = "[0.1]".parseJson()
try { o[0].toRational() } catch (e) { println(e.message) }
println(o[0].decimal(2) == 0.1)
E

# ranges past 2^62, decimal and %f with wide arithmetic, numbers as text for the sh library
t exact-sweep "the range has more elements than fit in 64 bits, so no size; loop over it with for -9223372036854775808 0"\
" -9223372036854775808 [9223372036854775800, 9223372036854775803, 9223372036854775806] [-9223372036854775808,"\
" -9223372036854775807] 10000000000.000000 0.3333333333333333 33555456.03 33555456 [   -0.13|2.50    |-0002.68|+7.3| 0.5|3]"\
" 3 3 {\"0.5\":1,\"2\":2} null true false true s:12: exit needs a status from 0 to 255, not 256/1" <<'E'
try { println((0..9223372036854775807).size) } catch (e) { println(e.message) }
for (i in (-9223372036854775807 - 1)..9223372036854775807) { println(i); break }
println((9223372036854775807 downTo 0).last, (9223372036854775807 downTo -9223372036854775807 - 1).last, (9223372036854775800..9223372036854775807 step 3).toList(), (-9223372036854775807 - 1 until -9223372036854775806).toList())
println("%f".format(10000000000), "%.16f".format(1 / 3), "%.2f".format(1099511627776 / 32767), (1099511627776 / 32767).roundToInt())
println("[%8.2f|%-8.2f|%08.2f|%+.1f|% .1f|%.0f]".format(-1 / 8, 2.5, -2.675, 7.25, 1 / 2, 2.5))
env.N = 3
println(run { sh -c "echo \$N" }.text(), run { cat }.input(3).text(), [0.5: 1, 2: 2].toJson())
val m = [0.0009765625: "a"]
println(m["5404319552844598272.0".parseJson()], 1.toDouble() in [1: 0], 9007199254740992.toDouble() == 9007199254740993)
val x = 9007199254740992.toDouble()
println(x < 9007199254740993)
exit(256)
E

# a fraction is a box: a numerator and a denominator of 64 bits each
t exact-wide "100.017117585 true false 100 100.02 100.017 0.45359237123456 -0.45359237123456 true [1, 100, 100.017117585]"\
" [0.45359237123456: 2] true {\"0.45359237123456\":2} 1.9799315994393973883056640625 number overflow: the exact result of"\
" 1.9799315994393973883056640625 * 1.05 is too large to keep exactly (dialectsh keeps a numerator and a denominator of 64"\
" bits each); convert one operand first: x.toDouble() (approximate), or round: x.decimal(n) true s:15: 100.017117585 has a"\
" fraction part, so it is not a command argument (an exact number, as '/' gives, is not turned into a decimal quietly): for"\
" a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()/1" <<'E'
val kg = 220.5 * 0.45359237
println(kg, kg is Rational, kg is Int, kg.roundToInt(), kg.decimal(2), "%.3f".format(kg))
val lit = 0.45359237123456
println(lit, -lit, kg / 0.45359237 == 220.5, [kg, 1, 100].sorted())
val m = [:]
m[lit] = 1
m[lit * 2 / 2] = 2
println(m, m.keys[0] === lit, m.toJson())
var x = 1
for (i in 0 until 14) x = x * 1.05
println(x)
try { x * 1.05 } catch (e) { println(e.message) }
sleep(1 / 4611686018427387903)
println(run { echo ${kg.roundToInt()} }.text() == "100")
run { echo $kg }
E

# a rounding at the edge, a wide floorDiv/mod, toDouble is the nearest Double, .input's text
t exact-wide-edges "4611686018427387904 roundToInt: 9.3e+18 does not fit in dialectsh's integers (64 bits,"\
" -9223372036854775808 to 9223372036854775807); keep it as text, or x.toDouble() 6"\
" 0.999999999999999997397914786034789358382113277912139892578125 false 1/3 has a fraction part, so it is not a command"\
" argument (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep"\
" \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt() 0.5/0" <<'E'
try { println((4611686018427387903 + 0.5).roundToInt()) } catch (e) { println(e.message) }
try { println(9.3e18.toDouble().roundToInt()) } catch (e) { println(e.message) }
val b = 1 + 1 / 2305843009213693952
println(7.floorDiv(b), 7.mod(b), 0.830388368595748906 == "0.830388368595748906".toDouble())
try { println(run { cat }.input(1 / 3).text()) } catch (e) { println(e.message) }
println(run { cat }.input(0.5.toDouble()).text())
E

# hints for Kotlin's x.pow(n), maxOf { }, compareTo
t round20-hints "a number has no method 'pow'; dialectsh script says pow(x, n) a list has no method 'maxOf'; dialectsh"\
" script says map { … }.max(), or maxBy { … } for the element 1/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message) } }
val x = [1.5][0]
val xs = [[1]][0]
t { x.pow(2) }
t { xs.maxOf { it } }
println(x.compareTo(1))
E

# Kotlin's ',' format flag groups digits; only for %d and %f
t format-group "1,234,567.89|1,234,567|-1,000|+10,000.0|    1,234.50|42          |-0001,234.50|1,000|999|0.33 format: ','"\
" groups the digits of a number for %d and %f, not a string/0" <<'E'
println("%,.2f|%,d|%,d|%+,.1f|%,12.2f|%-,12d|%0,12.2f|%,.0f|%,d|%,.2f".format(1234567.891, 1234567, -1000, 9999.95, 1234.5, 42, -1234.5, 999.6.toDouble(), 999, 1/3))
try { "%,s".format("a") } catch (e) { println(e.message) }
E

# a map's lambdas take k, v; a one-parameter lambda (Kotlin's entry) is refused
t map-it "a=1 [2, 4] [1, 2] [key: a, value: 1] [key: b, value: 2] [b: 2] [a=2] [a: 1, b: 2]/0" <<'E'
val m = [a: 1, b: 2]
fun t(f) { try { f() } catch (e) { println(e.message) } }
m.filter { k, v -> v < 2 }.forEach { k, v -> println("$k=$v") }
println([1, 2].map { it * 2 }, m.entries.map { it.value })
t { m.forEach { println(it) } }
t { println(m.filter { e -> e.value > 1 }) }
t { println(m.filter { it.key == "a" }.map { "${it.key}=${it.value + 1}" }) }
m.forEach { }
println(m)
E
# a stored one-parameter lambda gets the entry as one written at the call does (a hidden trace parameter is not counted);
# a two-parameter one gets k, v; untrusted too
for u in "" 2; do DSH_UNTRUSTED=$u t "map-stored-lambda${u:+-$u}" "[1, 2] [b: 2] 1 [a: a, b: b] [a1, b2] a/0" <<'E'
val m = [a: 1, b: 2]
val f = { e -> e.value }
val p = { e -> e.value > 1 }
val g = { k, v -> k + v }
println(m.map(f), m.filter(p), m.count(p), m.mapValues { e -> e.key }, m.map(g))
m.forEach({ e -> if (e.value == 1) println(e.key) })
E
done
# the same for a lambda that uses it, stored in a value or passed on by a function: forEach, map, filter, mapValues and
# count give it the entry, inline or stored alike ({ it } used to give the key once stored); any and all are list
# methods, on m.entries; untrusted too
for u in "" 2; do DSH_UNTRUSTED=$u t "map-stored-it${u:+-$u}" "[[key: a, value: 1]] [[key: a, value: 1]] [a, b] [a, b] [b:"\
" 2] [b: 2] 1 1 [a: 10, b: 20] [a: 10, b: 20] a a [a, b] true false true false/0" <<'E'
val m = [a: 1, b: 2]
val f = { it }
println([a: 1].map { it }, [a: 1].map(f))
val k = { it.key }
val p = { it.value > 1 }
val t = { it.value * 10 }
println(m.map { it.key }, m.map(k), m.filter { it.value > 1 }, m.filter(p), m.count { it.value > 1 }, m.count(p), m.mapValues { it.value * 10 }, m.mapValues(t))
val pr = { if (it.value == 1) println(it.key) }
m.forEach { if (it.value == 1) println(it.key) }
m.forEach(pr)
fun keysOf(m, g) = m.map(g)
println(keysOf(m) { it.key })
println(m.entries.any { it.value > 1 }, m.entries.all(p), m.entries.any(p), m.entries.all { it.value > 1 })
E
done


# Groovy's regex operators and habits name dsh's forms; maxBy compares list keys as sortedBy does
t groovy-find "s:1:13: dialectsh script has no '=~' (Groovy's find): write re { … }.find(s), or re { … }.containsMatchIn(s) for a Boolean [D2]/2" <<'E'
val r = "a" =~ "b"
E
t groovy-match "s:1:13: dialectsh script has no '==~' (Groovy's whole match): write re { … }.matches(s) [D2]/2" <<'E'
val r = "a" ==~ "b"
E
t groovy-slashy "s:1:9: a regex is re { … } in dialectsh script (Groovy's /…/ is not a string here) [D2]/2" <<'E'
val r = /abc/
E
t groovy-def-fun "s:1:1: dialectsh script has no 'def': write fun for a function [D2]/2" <<'E'
def retry(n) { }
E
t groovy-thread "s:1:1: unknown name 'Thread'; sleep(seconds) pauses the script: sleep(0.25) for 250 ms [D5]/2" <<'E'
Thread.sleep(100)
E
t groovy-maxby-match "[a: 1, b: 3] a condition needs a Boolean, not a Match; test it: x != null/0" <<'E'
println([[a: 1, b: 2], [a: 1, b: 3], [a: 0, b: 9]].maxBy { [it.a, it.b] })
try { if (re { a }.find("a")) println(1) } catch (e) { println(e.message) }
E

# sh habits in code name dsh's forms
t sh-in-code-echo "s:2:3: this looks like a shell command; write run { echo \$i } [D12]/2" <<'E'
for (i in 1..3) {
  echo $i
}
E
t sh-in-code-if "s:1:12: a command in dialectsh script is run { echo … } [D12]/2" <<'E'
if (2 > 1) echo yes
E
t sh-in-code-ls "s:2:3: unknown name 'ls'; this looks like a shell command; write run { ls -l } [D5]/2" <<'E'
for (i in 1..3) {
  ls -l
}
E
# blind test 171: a line of shell in a script is told with the run { } it wants
t sh-in-code-line "s:1:1: this looks like a shell command; write run { head -n 5 app.log } [D12]/2" <<'E'
head -n 5 app.log
println(1)
E
t sh-in-code-line2 "s:2:1: this looks like a shell command; write run { du -sh . } [D12]/2" <<'E'
println(1)
du -sh .
E
t sh-in-code-line3 "s:1:1: unknown name 'uniq'; this looks like a shell command; write run { uniq -c } [D5]/2" <<'E'
uniq -c
E
t sh-in-code-long "s:1:1: this looks like a shell command; write run { grep -c ERROR app.log a-rather-long-file-name.log … } [D12]/2" <<'E'
grep -c ERROR app.log a-rather-long-file-name.log another-one.log third.log
E
# a declared name is not taken for a command
t sh-in-code-declared "s:2:9: one statement per line; put ';' between statements [D12]/2" <<'E'
val head = 3
head -n 5 app.log
E
# blind test 198: a word after an unquoted '|' run as a command
t run-pipe-in-word "s:1: %s: not found (a '|', ';' or '&' in a word ends the command: quote the word that holds it, as 'a|b')/127" <<'E'
run { echo a|%s }
E
# blind test 185: a path on its own line (the write left out)
t path-dropped "s:2:3: a path on its own line is dropped: File(…) / name only names the file; to write it: (File(…) / name).writeText(text) [D36]/2" <<'E'
for (r in [1]) {
  File("conf") / "x.conf"
}
E
# blind test 207: Kotlin's infix matches
t infix-matches "2 true false true 4/0" <<'E'
val d = ["2026-01-02", "x-1", "2026-1-1"]
val bad = d.filter { !(it matches re { \d{4}-\d{2}-\d{2} }) }.size
println(bad, "abc" matches re { a.c }, "abcd" matches re { a.c }, "12" matches re { [0-9]+ } && true)
val matches = 3
println(matches + 1)
E
t sh-env-name "s:1:12: unknown name 'HOME'; the environment is env.HOME (in a command \${env.HOME}) [D5]/2" <<'E'
run { echo $HOME }
E
t sh-for "s:1:5: dialectsh script's loop is for (x in xs) { … }: for (i in [1, 2, 3]), for (f in glob(\"*.txt\")), for (i in 1..3) [D2]/2" <<'E'
for i in 1 2 3; do echo $i; done
E
t sh-if-test "s:1:4: dialectsh script's if is if (condition) { … }; a test of sh is run { test -f x }.ok() [D2]/2" <<'E'
if [ -f x ]; then echo y; fi
E
t sh-jobs "s:1:7: 'jobs' is not a command here; a job is a value: val j = run { … }.start(), then j.wait() or j.kill() [E19]/2" <<'E'
run { jobs }
E

# edges of exact numbers, ',' with %d, JSON names, map lambdas via ?.
t exact-number-edges "4611686018427387904 integer overflow: the result of 'floorDiv' does not fit in 64 bits"\
" (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble() toJson: two keys"\
" become the JSON name \"1\" (an integer and a string); a JSON object's names are text 4503599627370497 0 true"\
" 100000000000000000.1 0.0000000000000000002 0.00000000000000000021684043449710088680149056017398834228515625"\
" -0.00|-0.00|0.00|0.13 1,000 format: %d takes no precision (.5) with ',' [[key: a, value: 7]] true 0 1/4611686018427387903"\
" has a fraction part, so it is not a command argument (an exact number, as '/' gives, is not turned into a decimal"\
" quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or"\
" x.roundToInt() false false false true/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e.message) } }
t { println((4611686018427387903 + 0.5).floorDiv(1.toDouble())) }
t { println(9.3e18.toDouble().floorDiv(1)) }
t { println([1: 1, "1": 2].toJson()) }
println(4503599627370497.toDouble().roundToInt(), 0.49999999999999994.toDouble().roundToInt())
val x = 220.5 * 0.45359237
println(x.decimal(18) == x, 100000000000000000.1, 2e-19, pow(2, -62))
println("%+,.2f|%.2f|%,.2f|%.2f".format(-0.001, -0.001.toDouble(), 1e-30.toDouble(), 0.125.toDouble()))
println("%,d".format(1000.toDouble()))
t { "%,.5d".format(12) }
val m = [a: 7]
t { println(m?.map { it }) }
val Thread = 1
val Z = 2
println(Thread<Z, 0)
data class Vars(val RATE)
t { run { true }.env(Vars(1 / 4611686018427387903)).ok() }
println(1/1024 == 5.404319552844598272e18.toDouble(), 1/1024 === 5.404319552844598272e18.toDouble(), 1 === 1.0.toDouble(), 2 === 2)
E

# a SQL row knows its columns; split/replace refuse regex escapes; Java's forms
t java-row "a 5 null the row has no column 'totl' (it has Customer, total); r[\"totl\"] gives null for a column that may be missing/0" <<'E'
val db = sqlite.memory()
sql(db) { create table o(customer text, total integer) }
sql(db) { insert into o values ('a', 5) }
val r = sql(db) { select customer as Customer, total from o }[0]
println(r.Customer, r.total, r["totl"])
try { println(r.totl) } catch (e) { println(e.message) }
E
t java-split "split takes text, not a regex: this string holds no \"\\\\.\", though the regex \\. matches in it; for the"\
" regex write split(re { \\. }); for the text with its backslashes, split(re { \\\\\\. }) plain text D:\\x [abc] [1, 2, 3]"\
" [a, b] a b true|false|TRUE/0" <<'E'
try { "1.2.3".split("\\.") } catch (e) { println(e.message) }
println("plain text".replace("\\*", "*"), "D:\\x".replace("C:\\data\\", "/mnt/"), "abc".split("\\d"))
println("1.2.3".split(re { \. }), "a\\.b".split("\\."))
print("a%nb%n%b|%b|%B%n".format(1, null, true))
E
t java-dataclass-body "s:1:32: a data class has no body in dialectsh script: write its functions outside, taking it: fun total(m) = m.a + m.b [D2]/2" <<'E'
data class Money(val a, val b) {
  fun plus(o) = 1
}
E
t java-for "s:1:6: dialectsh script's loop is for (l in xs): no type before the name [D2]/2" <<'E'
for (String l : ["a"]) println(l)
E
t java-switch "s:3:1: dialectsh script has no switch/case: write when (x) { 1 -> … ; in 2..3 -> … ; else -> … } [D2]/2" <<'E'
val x = 1
switch (x) {
case 1: println(1)
}
E
t java-date "s:1:9: unknown name 'LocalDate'; a time in dialectsh script is a number of seconds since 1970 UTC: now(),"\
" \"2026-11-29T10:15:00Z\".toEpoch(), t.utcText(\"%Y-%m-%d\"), t.localText(); a duration is a difference of seconds [D5]/2" <<'E'
val d = LocalDate.now()
E

# a map looked up by a map or list is an error; a list's own words; one-word commands
t py-lookup "a map key is a string, number or Boolean, not a map; for (e in m) gives entries: e.key and e.value, or for ((k,"\
" v) in m) false false a map key is a string, number or Boolean, not a list; for a list, a joined string can be the key:"\
" k.joinToString(\",\") x: No such file 1/0" <<'E'
val d = [a: 1]
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { for (k in d) println(d[k]) }
t { [1] in d }
t { d.containsKey([1]) }
t { [1].groupBy { [it, 2] } }
t { run { "/tmp/no such dir/x" } }
for ((k, v) in d) println(d[k])
E
t py-argv-dash "s:2: argument 1 of ls starts with '-' (a value is never an option, in a list too): a command kept in a list"\
" holds no options; write them in the block (run { ls -l … }), or pass the list on as options and all: \${xs!}/1" <<'E'
val argv = ["ls", "-l", "/tmp"]
run { $argv }
E
t py-cmd-line "s:2: 'ls /nonexistent': not a command: a value is one word, all of its text; give the words as a list (run {"\
" \$words }), or a command line to sh: run { sh -c \$line }/127" <<'E'
val cmd = "ls /nonexistent"
run { $cmd }
E

# a used lambda ending in run { } is refused (D29); a / n * n and when (a / b) over whole
# numbers are Kotlin's integer division habit (D30); ln; split(sep, 1); an entry tested with in; replace takes text
t tb-lambda-run "s:2:1: this lambda's value is used, but it ends in run { }, which runs the command and gives null; write run"\
" { … }.ok() for a test, .text() for the output, .status() for the exit status [D29]/2" <<'E'
val xs = ["a", "b"]
println(xs.filter { run { test -n $it } })
E
t tb-lambda-run-ok "[a] [a] [a] 2/0" <<'E'
val xs = ["a", ""]
println(xs.filter { run { test -n $it }.ok() }, xs.take(1).map { run { echo $it }.text() }, xs.take(1).map { it })
xs.forEach { run { true } }
val js = xs.map { run { true }.start() }
js.forEach { it.wait() }
println(js.size)
E
# a / n * n is a again: '/' is exact, so the quotient composes (a divisibility test is a % n == 0, Kotlin's truncation
# (a div n) * n); the same with a name for the quotient (spec/10 "/")
t tb-div "80 7.0 75/0" <<'E'
val s = 75
println(80 / 10 * 10, 7.toDouble() / 2 * 2)
println(s / 10 * 10)
E
t tb-div-neg "-6 -8 -8 7/0" <<'E'
println((-7 / 2).toInt() * 2, (-7).floorDiv(2) * 2)
println(-8 / -2 * -2)
println(7 / -2 * -2)
E
t tb-when-div "seven other/0" <<'E'
val s = 75
when (70 / 10) { -1 -> println("neg"); 7 -> println("seven"); else -> println("other") }
when (s / 10) {
  7 -> println("seven")
  8, 9 -> println("more")
  else -> println("other")
}
E
# a range holds integers, so 'in' a range with 7.5 is an error: the same for the quotient inline and named
t tb-when-div-range "s:3: 'in' a range: 7.5 is not an integer, and a range holds integers only; compare the bounds (x >= a"\
" && x <= b), or round first: x.roundToInt() s:5: 'in' a range: 7.5 is not an integer, and a range holds integers only;"\
" compare the bounds (x >= a && x <= b), or round first: x.roundToInt()/0" <<'E'
fun t(f) { try { f() } catch (e) { println(e) } }
val s = 75
t { when (s / 10) { 7 -> println("seven"); in 8..9 -> println("more"); else -> println("other") } }
val q = s / 10
t { when (q) { 7 -> println("seven"); in 8..9 -> println("more"); else -> println("other") } }
E
# extracting the quotient into a name changes nothing: no rule keyed on how a / n * n is written; zero and overflow
# still fail, inline and named alike
t tb-div-extract "7 7 7 7 7 other other division by zero division by zero number overflow number overflow 7 7 true true/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message.substringBefore(":")) } }
val n = 2
val q = 7 / n
println(7 / n * n, q * n, 7 / n * (n), n * (7 / n), (7 / 2) * 2)
when (7 / 2) { 3 -> println("three"); else -> println("other") }
when (q) { 3 -> println("three"); else -> println("other") }
t { 7 / 0 * 0 }
val z = 0
t { val r = 7 / z; r * z }
t { -9223372036854775808 / 3 * 3 }
t { val m = -9223372036854775808 / 3; m * 3 }
println(7 / 0x2 * 0x2, 7 / 1_0 * 10)
println(7 % 2 == 1 && (7 div 2) * 2 == 6, 8 % 2 == 0)
E
t tb-div-ok "37.5 75 75 seven and a half seven/0" <<'E'
val s = 75
println(s / 10 * 5, s * 10 / 10, s / 2.0 * 2.0)
when (s / 10) { 15 / 2 -> println("seven and a half"); else -> println("other") }
when (s.floorDiv(10)) { 7 -> println("seven"); else -> println("other") }
E
t tb-misc "0.0 -0.6931471805599453 ln(0) has no value: ln takes a number above 0 [k=v=w] [k, v=w] a map key is a string,"\
" number or Boolean, not a map; for (e in m) gives entries: e.key and e.value, or for ((k, v) in m) false false a*b C:/Users/x/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { ln(1) }
t { ln(1 / 2) }
t { ln(0) }
t { val n = 1; "k=v=w".split("=", n) }
t { "k=v=w".split("=", 2) }
val d = [a: 1]
val o = [a: 0]
t { for (k in d) println(k in o) }
t { [1] in d }
t { "{\"key\": \"a\", \"value\": 1}".parseJson() in d }
t { "a*b".replace("\\*", "*") }
t { "C:\\Users\\x".replace("\\", "/") }
E
t tb-split1 "s:1:17: split(sep, 1) is the whole string (a limit counts pieces, as in Kotlin); to split once write split(sep, 2) [D30]/2" <<'E'
println("1.2.3".split("\\.", 1))
E
t tb-let-run "ok/0" <<'E'
val d: String? = "/tmp"
d?.let { run { true } }
println([a: 1].getOrElse("b") { run { true } } ?: "ok")
E
# transparent grouping (spec/10 "Transparent grouping"): parentheses never decide statement
# or value; a command block in parentheses as a statement or a lambda's last line is D29 (it used to capture and drop).
# A try whose bodies end in a command and a let whose value is used are D29 at the end of a lambda; nested run is E14
GP="parentheses do not capture a command's output: write run { … }.text() for the output, or drop the parentheses to run it"
GV="this lambda's value is used, but it ends in run { }, which runs the command and gives null;"
GW="write run { … }.ok() for a test, .text() for the output, .status() for the exit status"
t group-paren-stmt "s:2:1: $GP [D29]/2" <<'E'
println("a")
(run { echo hi })
E
ck group-load "s:1:1: $GP [D29] s:2:1: $GP [D29] s:3:1: $GP [D29] s:4:1: $GP [D29] s:5:1: $GP [D29] s:7:3: $GP [D29] s:10:1: $GV $GW [D29]\
 s:11:1: $GV $GW [D29] s:12:1: $GV $GW [D29]/1" <<'E'
println([1].map { (run { echo hi }) })
fun g() { ((run { echo hi })) }
1.let { (run { echo hi }) }
[1].forEach { (run { echo $it }) }
val f = { (run { echo hi }) }
fun h(c) {
  if (c) { (run { echo hi })
    return "y" }
  return "x" }
println([1].map { try { run { echo hi } } catch (e) { run { echo err } } })
val v = 1.let { run { echo hi } }
println([1].map { it.let { run { echo hi } } })
E
t group-nested-run "s:1:29: no brace expansion; quote '{' [E14]/2" <<'E'
println([1].map { run { run { echo hi } } })
E
# early return inside a grouped block: the operand of return is a value, parentheses or not, as is an initializer and a
# branch used as a value; let as a statement and also run the command; { { run { } } } gives a lambda
t group-value "hi x hi x [hi] a b c d e f 1 [function]/0" <<'E'
fun f(c) { if (c) { return (run { echo hi }) }
  return "x" }
fun g(c) { if (c) { return run { echo hi } }
  return "x" }
println(f(true), f(false), g(true), g(false), [1].map { (run { echo hi }.text()) })
val v = (run { echo a })
println(v, if (true) { (run { echo b }) } else "x")
1.let { run { echo c } }
val x: Int? = 2
x?.let { y -> y.let { run { echo d } } }
[1].forEach { it.let { run { echo e } } }
println(1.also { run { echo f } }, [1].map { { run { echo hi } } })
E

# design note items 5 and 4 (user's go): descending sort keys get a hint; named regex groups
t sort-desc-hint "s:2:23: unknown name 'compareByDescending'; sortedBy { [first key, second key] }; a descending text key: sort"\
" twice, the other key first (sorts are stable): sortedBy { it.name }.sortedByDescending { it.dept }; a descending number:"\
" sortedBy { [it.dept, -it.n] } [D5]/2" <<'E'
val xs = [[d: "a", n: "x"]]
println(xs.sortedWith(compareByDescending { it.d }))
E
t re-named "2026 11 null Groups(year=2026, mon=11, day=null) Groups has no property 'yeer'; the pattern names year, mon, day"\
" [2026, 1999] 11/2026 Match has no property 'named'; a match has value, start, end and groups (groups[0] the whole match,"\
" groups[1] the first group), and named when the pattern names its groups: (?<year>…) re: a group name is used twice; give"\
" each group its own name/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val r = re { (?<year>\d{4})-(?<mon>\d\d)(-(?<day>\d\d))? }
val m = r.find("on 2026-11 ok")
println(m.named.year, m.named.mon, m.named.day, m.named)
t { m.named.yeer }
println(r.findAll("2026-10-03 1999-01").map { it.named.year })
println(r.replace("2026-11") { "${it.named.mon}/${it.named.year}" })
t { re { (\d+) }.find("a1").named }
t { "(?J)(?<a>x)|(?<a>y)".toRegex() }
E

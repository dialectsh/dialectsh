# SPDX-License-Identifier: MIT

# Block embedding corner cases.
t re-value-x "false null ad min aa1/0" <<'E'
val user = "#"
println(re { (?x) ^ ${user} : \d+ $ }.find("anything at all") != null)
val name = "ad min"
println(re { (?x) ^ ${name} $ }.find("admin")?.value, re { (?x) ^ ${name} $ }.find("ad min")?.value)
val d = "1"
println(re { (.)\1${d} }.find("aa1")?.value)
E
t re-value-class "s:2:15: \${ } inside a [ ] class would be the characters \$ { … } (a class takes no value); for one of a"\
" value's characters write (?:\${a}|\${b}), or build the pattern as text: \"[…]\".toRegex() [R3]/2" <<'E'
val x = "+"
println(re { [${x}] })
E
t re-value-quoted "s:2:16: \${ } inside \\Q…\\E: a value is always taken as its own characters; write \${…} outside \\Q…\\E [R3]/2" <<'E'
val x = "+"
println(re { \Q${x}\E })
E
t re-value-token "s:2:16: a value cannot complete the token before it (\\x…, \\p…, (?…), {n}): it goes in as its own"\
" characters; for a computed pattern build the text: \"a{\${n}}\".toRegex() [R3]/2" <<'E'
val n = 3
println(re { a{${n}} })
E
t re-x-matches "a true } ab}c/0" <<'E'
println(re { (?x) a # c }.find("a")?.value, "a".matches(re { (?x) a # c }))
println(re { \Q}\E }.find("a}b")?.value, re { [[:alpha:]}]+ }.find("ab}c")?.value)
E
t re-no-fence "s:1:12: re has no {{ }} fence (sh, awk and make have one), so the inner braces would be part of the text; for"\
" text that starts with '{' put a blank first: re { {…} } [D1]/2" <<'E'
println(re {{ \d{2} }})
E
t jq-no-fence "s:1:20: jq has no {{ }} fence (sh, awk and make have one), so the inner braces would be part of the text; for"\
" text that starts with '{' put a blank first: jq { {…} } [D1]/2" <<'E'
println(jq([a: 7]) {{ a }})
E
t awk-assign-operand "[z, b, c, min is 2]/0" <<'E'
run { sh -c 'printf "a 1\nb 2\nc 3\n" > data.txt; printf "z 9\n" > min=0' }
val f = "min=0"
println(awk([min: 2], f, "data.txt") { $2 >= min { print $1 } END { print "min is " min } }.lines())
E
t awk-incr-div "[0.5, }, /]/0" <<'E'
run { sh -c 'echo a > one.txt' }
println(awk("one.txt") { { print NR++ / 2 ; print "}" } END { print "/" } }.lines())
E
t sh-brace-word "{a,b} in grp/0" <<'E'
sh { echo {a,b} }
sh { f() { echo in; }; f; { echo grp; } }
E
t sh-tight-brace "s:1:3: unfinished sh block: as in sh, a '}' ends it only as a word of its own (after a blank, ';' or a line"\
" end): sh { echo a }, not sh { echo a}; braces inside a word ({a,b}) are text [H1]/2" <<'E'
sh{echo tight}
E
t sh-dash-operand "-rf x c/0" <<'E'
val x = "-rf"
sh(x) { printf '%s\n' "$1" }
run { sh -c 'echo $1' zero x }
sh("a", ["b", "c"], "d") { echo "$3" }
E
t sh-null-operand "s:1: \$2 of sh -c is null; for 'maybe nothing' write \${x?}/1" <<'E'
sh("a", null) { echo "$1" }
E
t d29-block-name "s:1:1: this lambda's value is used, but it ends in sh { }, which runs the command and gives null; write sh {"\
" … }.ok() for a test, .text() for the output, .status() for the exit status [D29]/2" <<'E'
println([1, 2].map { sh { echo x } })
E
# options of library methods and prelude functions (spec/16 L1): a box before the trailing lambda
t opt-join "[<1>, <2>] 1; 2 1-2! a+b/0" <<'E'
val xs = [1, 2]
println(xs.joinToString(prefix = "[", postfix = "]") { "<$it>" })
println(xs.joinToString(separator = "; "), xs.joinToString("-", postfix = "!"), ["a", "b"].joinToString(separator = "+", prefix = null))
E
t opt-unknown-known "s:1:26: joinToString has no option 'sep'; its options are separator, prefix, postfix [D8]/2" <<'E'
println([1].joinToString(sep = ","))
E
# a receiver the compiler cannot know: a name no kind's method of that name takes is D8
t opt-unknown-runtime "s:2:26: joinToString has no option 'sep'; its options are separator, prefix, postfix [D8]/2" <<'E'
fun f() = [1, 2]
println(f().joinToString(sep = ","))
E
t opt-none-runtime "s:2: joinToString takes no options (no name = value) on a string/1" <<'E'
fun f() = " x "
println(f().joinToString(separator = 1))
E
t opt-twice "s:2: joinToString: 'separator' is given twice, in order and by name/1" <<'E'
fun f() = [1, 2]
println(f().joinToString(",", separator = ";"))
E
t opt-positional "s:1:5: task takes 1 argument and its options by name: task(\"name\", deps = [\"a\"]) { … } [D8]/2" <<'E'
task("b", ["a"]) { }
E
t opt-lambda-named "s:2:10: named arguments need a function declared with fun, or one of the prelude [D8]/2" <<'E'
val g = { x -> x }
println(g(x = 1))
E
t opt-task "a b/0" b <<'E'
task("a") { println("a") }
task("b", deps = ["a"], desc = null) { println("b") }
E
t opt-safe "null x1/0" <<'E'
val n = null
println(n?.joinToString(prefix = "x"), [1]?.joinToString(prefix = "x"))
E

# soft block names (spec/16 L7): cli and sel are blocks unless the script declares the name
t soft-val-cli "docker 2/0" <<'E'
val cli = "docker"
val sel = 1
println(cli, sel + 1)
E
t soft-fun "3 2 2/0" <<'E'
println(cli(), sel(1), cli2([1, 2]))
fun cli() = 3
fun sel(x) = x + 1
fun cli2(x) = x.size
E
t soft-call-above "2/0" <<'E'
println(cli([1, 2]))
fun cli(x) = x.size
E
t soft-block-above "s:2:5: 'sel' is used as the query block on line 1; a function of this name stands above its first use"\
" (functions are known in the whole file), or give it another name [D3]/2" <<'E'
val q = sel { .a }
fun sel(f) = f(1)
E
t soft-lambda-param "[2, 3] sel { .a }/0" <<'E'
println([1, 2].map { sel -> sel + 1 })
println(sel { .a })
E
t soft-later-val "1/0" <<'E'
val q = { sel { .a } }
println(1)
val sel = 1
E
t soft-scope-restored "x sel { .a }/0" <<'E'
try { throw "x" } catch (sel) { println(sel) }
println(sel { .a })
E
t soft-declared-hint "s:2:15: expected an expression, found '.'; 'sel' is declared on line 1, so sel { } is not the query block there [D2]/2" <<'E'
val sel = 1
val q = sel { .a }
E
t soft-cli-block "2/0" -vv <<'E'
val o = cli(args) { -v, --verbose: count }
println(o.verbose)
E
t soft-hard-names "s:1:5: 'sql' is a block language and cannot be a name [D3]/2" <<'E'
val sql = 1
E

# prelude names of spec/16 (L5): async tasks are built (WP4); a declaration shadows the names
t prelude16-stub "function 1/0" <<'E'
println(scope)
println(scope { 1 })
E
t prelude16-shadow "4 ok/0" <<'E'
val math = 3
fun script() = "ok"
println(math + 1, script())
E


t rv-cli-nested "1/0" <<'E'
println(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(cli(1)))))))))))))))))))))))))))))))))))))))))
fun cli(x) = x
E
t rv-nested-fun "sel { .a }/0" <<'E'
println(sel { .a })
fun g() { fun sel(f) = f(); return sel { 1 } }
E
t rv-sibling-scopes "1/0" <<'E'
if (false) { val q = sel { .a } }
if (true) { fun sel(f) = f(1); println(sel { it }) }
E
t rv-unbraced-body "sel { .x }/0" <<'E'
if (false) val sel = 1
println(sel { .x })
E
t rv-destructured-after "1/0" <<'E'
val (sel, x) = [1, { sel { .x } }]
println(sel)
E
t rv-lambda-param-template "7/0" <<'E'
val f = { sel -> "${sel { 7 }}" }
println(f({ g -> g() }))
E
t rv-hint-first-token "s:2:18: expected an expression, found '*' [D2]/2" <<'E'
val sel = 1
val q = sel { 1 +* 2 }
E
t rv-prelude16-later-val "usage: tool FILE/0" <<'E'
fun usage() { println("usage: $script FILE") }
val script = "tool"
usage()
E
t rv-prelude-no-options "s:1:12: println takes no options (no name = value) [D8]/2" <<'E'
println(1, sep = "x")
E
t rv-safe-named-lazy "null/0" <<'E'
fun g(a) = a
val x = g(null)
fun f() { println("called"); return "," }
println(x?.joinToString(separator = f()))
E
t rv-method-no-options "s:2:15: filter takes no options (no name = value); named arguments work for functions declared with fun"\
" (and copy) and for a method's options [D8]/2" <<'E'
fun g(x) = x
g([1]).filter(transform = 1)
E
t rv-method-map-columns "s:2:12: map has no option 'transform'; its options are columns [D8]/2" <<'E'
fun g(x) = x
g([1]).map(transform = 1)
E
t rv-join-fn-before-box "2-4/0" <<'E'
println([1, 2].joinToString({ it * 2 }, separator = "-"))
E
t rv-parse-only "error csv/0" <<'E'
try { "a,b\n1".parseCsv(5) } catch (e: ParseFailure) { println("parse") } catch (e) { println(e.kind) }
try { "a\"b".parseCsvRows() } catch (e: ParseFailure) { println(e.format) }
E

# Syntax, numeric and collection diagnostics for common mistakes.
t ux-run-slash-comment "a http://x a//b/0" <<'E'
run {
  // a comment line, as # is
  echo a
  echo http://x a//b
}
E
t ux-run-slash-after "s:1:16: a comment needs its own line in a command block; here // and the words after it would be"\
" arguments of the command; for the text quote it: '//' [E7]/2" <<'E'
run { echo a   // not a comment here
}
E
t ux-run-slash-star "s:1:10: a comment needs its own line in a command block; here /* and the words after it would be arguments"\
" of the command; for the text quote it: '/*' [E7]/2" <<'E'
run { ls /* x */ }
E
t ux-text-pq "half 3.5 0.3 3.33 10/3 s:3: 10/3 is a fraction with no decimal form, so it is not put into text quietly ('/'"\
" is exact): for integer division write a div b, for a decimal x.decimal(2) or \"%.2f\".format(x), for the fraction itself x.toString()/1" <<'E'
println("half ${7 / 2}", 0.1 + 0.2, (10 / 3).decimal(2), (10 / 3).toString())
val avg = 10 / 3
println("avg ${avg}")
E
t ux-println-pq "s:1: 1/3 is a fraction with no decimal form, so it is not put into text quietly ('/' is exact): for integer"\
" division write a div b, for a decimal x.decimal(2) or \"%.2f\".format(x), for the fraction itself x.toString()/1" <<'E'
println(1 / 3)
E
t ux-div "3 -3 -3 -4 division by zero div takes integers, not 1.5; for the exact quotient write a / b, rounded down"\
" a.floorDiv(b), or round first: x.roundToInt()/0" <<'E'
println(7 div 2, -7 div 2, 7 div -2, (-7).floorDiv(2))
try { println(1 div 0) } catch (e) { println(e.message) }
try { println(1.5 div 2) } catch (e) { println(e.message) }
E
t ux-take-quot "s:2:25: a quotient as the count or index of take: '/' is exact, so this works only when the division comes out"\
" whole (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt() [D34]/2" <<'E'
val xs = [1, 2, 3]
println(xs.take(xs.size / 2))
E
t ux-range-quot "s:1:21: a quotient as a range end: '/' is exact, so this works only when the division comes out whole (xs.size"\
" / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt() [D34]/2" <<'E'
for (i in 0 until 7 / 2) println(i)
E
t ux-intdiv-hint "s:1: a number has no method 'intdiv'; dialectsh script says a div b (integer division toward zero, as"\
" Groovy's intdiv); a.floorDiv(b) rounds down/1" <<'E'
println(7.intdiv(2))
E
t ux-json-exact "true 2.5 1000 true match true/0" <<'E'
val c = "{\"ratio\": 0.1, \"n\": 2.50, \"big\": 1e3}".parseJson()
val w = when (c.ratio) {
  0.1 -> "match"
  else -> "no"
}
println(c.ratio == 0.1, c.n, c.big, c.big is Int, w)
val d = json { {"r": 0.1} }
println(d.r == 0.1)
E
t ux-sql-exact "true 0.30000000000000004 0.5/0" <<'E'
val db = sqlite.open(":memory:")
val r = sql(db) { select 0.1 as x, 0.1 + 0.2 as y }[0]
println(r.x == 0.1, r.y, sql(db) { select ${0.25} * 2 as z }[0].z)
E
t ux-fun-run "s:1:15: fun build() = run { … } would give the command's output as text, so a call as a statement would show"\
" nothing: to run the command write fun build() { run { … } }; for its output write = run { … }.text() [D32]/2" <<'E'
fun build() = run { echo building }
build()
E
t ux-fun-run-text "hi/0" <<'E'
fun now() = run { echo hi }.text()
println(now())
E
t ux-sh-set-e "a s:1: sh: exit status 1/1" <<'E'
sh {
  echo a
  false
  echo b
}
E
t ux-sh-set-e-off "after 1/0" <<'E'
println(sh { set +e; false; echo after }.text(), sh { false | cat }.status())
E
t ux-dash-marker "xa/0" <<'E'
val o = ["-n", "x"]
run { echo ${o!} }
val none = []
run { echo a ${none!} }
E
t ux-dash-marker-alone "s:2:13: \${x!} passes a value or a list as whole words that may be options; it stands alone, not in"\
" quotes or with other text [E17]/2" <<'E'
val x = "-n"
run { echo "${x!}" }
E
t ux-dash-after-option "-m| -5 degrees| s:4: argument 3 of printf starts with '-' and looks like an option, after -m: if it"\
" is -m's value write \${x!} (it may start with '-'), or join them: -m=\$x or -m\$x/1" <<'E'
val msg = "-5 degrees"
run { printf '%s|\n' -m $msg }
val v = "-v"
run { printf "%s|" -m $v }
E
t ux-dash-printf-hint "-v s:3: argument 2 of printf starts with '-' (a value is never an option): a '--' after printf's"\
" format is printed; put it first: printf -- '%s\\n' \$x, or write \${x!}/1" <<'E'
val v = "-v"
run { printf -- '%s\n' $v }
run { printf '%s' $v }
E
# trouble to the left of a "no" is not hidden by it: grep's 2 in the first stage raises though the last stage says 1
t ok-trouble-left "false false 1 s:4: grep: exit status 2 note: for grep a status above 1 is trouble, not 'no', so .ok()"\
" raises; for any failure as false write .status() == 0, or take the status as an answer: .allow([grep: 2])/2" <<'E'
println(run { grep a | grep x }.input("a").ok())
println(run { grep "[" 2>/dev/null | grep x }.allow([grep: 2]).input("a").ok())
println(run { grep "[" 2>/dev/null | grep x }.input("a").status())
println(run { grep "[" 2>/dev/null | grep x }.input("a").ok())
E
t ux-ok-status "false false grep: /nonexistent-ux: No such file or directory s:2: grep: exit status 2 note: for grep a"\
" status above 1 is trouble, not 'no', so .ok() raises; for any failure as false write .status() == 0, or take the status as"\
" an answer: .allow([grep: 2])/2" <<'E'
println(run { sh -c "exit 6" }.ok(), run { grep -q zzz /dev/null }.ok())
println(run { grep -q root /nonexistent-ux }.ok())
E
t ok-grep-invalid "2 false caught 2/0" <<'E'
val status = run { grep "[" 2>err }.input("abc").status()
println(status, status == 0)
try { println(run { grep "[" 2>err }.input("abc").ok()) } catch (e: CommandFailure) { println("caught", e.status) }
E
t ux-data-size "'size' on a map read from data could be its field or its count: write m[\"size\"] for the field (null when"\
" missing), m.count() for the count 'keys' on a map read from data could be its field or its keys: write m[\"keys\"] for the"\
" field (null when missing), m.map { k, _ -> k } for the keys 2 3 [size, a] 1/0" <<'E'
val m = "{\"size\": 3, \"a\": 1}".parseJson()
try { println(m.size) } catch (e) { println(e.message) }
try { println(m.keys) } catch (e) { println(e.message) }
println(m.count(), m["size"], m.map { k, _ -> k }, [a: 1].size)
E
t ux-sql-quote-var "s:3:28: \$pat inside SQL quotes is text, not the script's pat; values are bound outside the quotes: '%' ||"\
" \$pat || '%' (|| joins text in SQL) [S6]/2" <<'E'
val db = sqlite.open(":memory:")
val pat = "x"
println(sql(db) { select '%$pat%' as p })
E
t ux-sql-quote-ok "[[p: %x%, q: \$other]]/0" <<'E'
val db = sqlite.open(":memory:")
val pat = "x"
println(sql(db) { select '%' || $pat || '%' as p, '$other' as q })
E
t ux-awk-var "s:2:20: min in awk { } is awk's own variable (empty unless the program sets it), not the script's min; give it to"\
" awk: awk(min = min) { … } [A2]/2" <<'E'
val min = 2
println(awk { $1 > min }.input("1\n3\n").text())
E
t ux-awk-var-given "3 2/0" <<'E'
val min = 2
println(awk([min: min]) { $1 > min }.input("1\n3\n").text(), awk { BEGIN { n = 2; print n } }.text())
E
# the names of a map literal in any place; another argument that may be a map stops the check
t ux-awk-var-file-first "s:3:53: max in awk { } is awk's own variable (empty unless the program sets it), not the script's max;"\
" give it to awk: awk(max = max) { … } [A2]/2" <<'E'
val min = 2
val max = 3
println(awk("f.txt", [min: min]) { $1 > min && $1 < max })
E
t ux-awk-var-file-given "3 3/0" <<'E'
run { printf '1\n3\n' > f.txt }
val min = 2
val f = "f.txt"
val vars = [min: min]
println(awk("f.txt", [min: min]) { $1 > min }.text(), awk(f, vars) { $1 > min }.text())
E
t ux-jq-var "s:2:24: \$key in jq { } is jq's own variable (not defined here), not the script's key; a script value goes in as \${key} [Q2]/2" <<'E'
val key = "a"
println(jq([a: 1]) { .[$key] })
E
t ux-jq-var-ok "[1] [1]/0" <<'E'
val key = "a"
println(jq([a: 1]) { .[${key}] }, jq([a: 1]) { .a as $key | $key })
E
# reduce/foreach bind only their pattern, not the (init; update) after it
t ux-jq-var-reduce "s:2:47: \$y in jq { } is jq's own variable (not defined here), not the script's y; a script value goes in as \${y} [Q2]/2" <<'E'
val y = 5
println(jq([1, 2]) { reduce .[] as $x (0; . + $y) })
E
t ux-jq-var-patterns "[3] [[1, 3]] [3] [1]/0" <<'E'
val x = 0; val a = 0; val b = 0; val p = 0
println(jq([1, 2]) { reduce .[] as $x (0; . + $x) }, jq([1, 2]) { [foreach .[] as $x (0; . + $x)] | [.[0], .[1]] }, jq([1, 2]) { . as [$a, $b] | $a + $b }, jq([p: 1]) { . as {p: $p} ?// [$p] | $p })
E
t ux-type-literal "s:1:14: val n is declared Int, but its value is a String [D33]/2" <<'E'
val n: Int = "abc"
E
t ux-type-run "4 s:1: parameter x of twice is declared Int, but its value is a string/1" <<'E'
fun twice(x: Int): Int = x * 2
println(twice(2))
println(twice("2"))
E
t ux-type-list "s:1: val l is declared List<Int>, but element 1 of its value is a string/1" <<'E'
val l: List<Int> = "[1, \"a\"]".parseJson()
E
t ux-type-unknown "s:1:8: unknown type 'Foo'; a type is one of String, Int, Rational, Double, Number, Boolean, List, Map,"\
" Range, Function, Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout, Cancelled, Deferred, Response,"\
" Bytes, Sequence, File, Table, TableStream, Row, Any, Unit, a data class, or (A) -> B [D5]/2" <<'E'
val x: Foo = 1
E
t ux-type-hint "s:1:8: unknown type 'Char'; a character is a one-character String; a type is one of String, Int, Rational,"\
" Double, Number, Boolean, List, Map, Range, Function, Error, CommandFailure, ParseFailure, IOFailure, HttpFailure, Timeout,"\
" Cancelled, Deferred, Response, Bytes, Sequence, File, Table, TableStream, Row, Any, Unit, a data class, or (A) -> B [D5]/2" <<'E'
val c: Char = "a"
E
t ux-type-double "s:1:17: val d is declared Double, but its value is a Rational; a decimal is exact in dialectsh script (a"\
" Rational): declare it Number or Rational, or write x.toDouble() [D33]/2" <<'E'
val d: Double = 0.5
E
t ux-type-ok "1 null [x: 1] 2 3 2.5/0" <<'E'
val a: Int = 1
val b: String? = null
val c: Map<String, Int> = [x: 1]
val f: (Int) -> Int = { it + 1 }
data class P(val name: String, val age: Int)
val p = P("a", 3)
var t: Number = 1
t = 2.5
println(a, b, c, f(1), p.age, t)
E
t ux-type-assign "s:2:5: var n is declared Int, but its value is a String [D33]/2" <<'E'
var n: Int = 1
n = "x"
E
t ux-fun-main "s:1:5: fun main() is never called: a script runs from its first line and has no entry point; call main() at the"\
" end, or write the code at the top level [D35]/2" <<'E'
fun main() {
  println("never")
}
E
t ux-fun-main-called "ran/0" <<'E'
fun main() {
  println("ran")
}
main()
E
t ux-bare-lambda "s:1:1: a lambda that nobody calls: { … } on its own line is a lambda in dialectsh script (as in Kotlin), not"\
" a block, so its code would never run; for a scope write if (true) { … }, or a function [D35]/2" <<'E'
{ println("never") }
E

printf 'sh {\r\n  echo done\r\n}\r\nprintln(awk { BEGIN { print "x" }\r\n }.text().length)\r\n' | t crlf-blocks "done 1/0"
printf '\357\273\277println(1)\n' | t bom-start "1/0"

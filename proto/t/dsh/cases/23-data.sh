# SPDX-License-Identifier: MIT
X=$H/examples/scripts
printf 'a,b\n"one\ntwo",b\n' > good.csv
printf 'a,b\na\n' > width.csv
printf 'a,b\n"one\ntwo"x,b\n' > quote.csv
t data-audit 'good.csv OK 1 width.csv:2 parseCsv: line 2 has 1 field, the header 2 quote.csv:2 parseCsv: line 2: '\
'text after a closing quote; a quote inside a quoted field is doubled: ""/1' good.csv width.csv quote.csv < "$X/data-audit.dsh"
printf 'region;qty;price\n"East, NE";2;1.25\nWest;4;0.12\n"East, NE";3;0.05\n' > sales.csv
t data-sales 'region,orders,total "East, NE",2,2.65 West,1,0.48/0' sales.csv < "$X/data-sales.dsh"
printf '%s\n' '{"debug": false, "name": "my app"}' > config.json
printf '%s\n' 'hello {{name}} {{debug}} {{missing}}' > template.txt
t data-template 'hello my app false {{missing}}/0' config.json template.txt < "$X/data-template.dsh"

printf '{}\r\n\r\n{}\n' > bad.log
t data-lines 'bad.log 2 1 1 2 2 4/0' <<'E'
try { File("bad.log").readJsonLines() } catch (e: ParseFailure) { println(e.path, e.docLine) }
for (s in ["x,x", "x,", "x\n\ny", "a,b\n\"one\ntwo\",\"open", "a,b\n\"one\ntwo\",b\nx"]) {
  try { s.parseCsv() } catch (e: ParseFailure) { println(e.docLine) }
}
E

# Runs of empty lines can be part of a quoted field or padding after the final record.
t data-padding 'true [1] 2/0' <<'E'
val pad = "\r\n".repeat(8192)
println(("a\n\"x${pad}y\"" + pad).parseCsv()[0].a == "x${pad}y")
println(("1" + pad + " ").parseJsonLines())
try { ("1" + pad + "2").parseJsonLines() } catch (e: ParseFailure) { println(e.docLine) }
E

t data-split '["","猫","øab"] ["",""] ["","ø",""] 149999/0' <<'E'
println("猫øab".split("", limit = 3).toJson(), "".split("").toJson(), "ø".split("", 3).toJson())
println("a".repeat(150000).split("", limit = 3).last().length)
E

# A range inside a lazy operation need not fit in a list.
t data-ranges '[[a, 1], [b, 2]] [null, false, 1, 2] [2, 1]/0' <<'E'
println(["a", "b"].asSequence().zip(1..1000000000).toList())
println([[], [null, false], 1..1000000000].asSequence().flatMap { it }.take(4).toList())
println([2 downTo 1, 1..0].asSequence().flatMap { it }.toList())
E
t data-seq-change 'true true/0' <<'E'
val labels = ["a","b","c"]
val ids = [1,2,3]
try { ids.asSequence().zip(labels).onEach { labels.removeAt(0) }.toList() }
catch (e) { println(e.message.contains("l.toList().asSequence()")) }
try { [ids].asSequence().flatMap { it }.onEach { ids.removeAt(0) }.toList() }
catch (e) { println(e.message.contains("l.toList().asSequence()")) }
E

tb data-json-location '1 100004 3 4/0' <<'E'
for (s in ["[\"" + "x".repeat(100000) + "\"?]", "[\r\n1,\n   ?]"]) {
  try { s.parseJson() } catch (e: ParseFailure) { println(e.docLine, e.docColumn) }
}
E

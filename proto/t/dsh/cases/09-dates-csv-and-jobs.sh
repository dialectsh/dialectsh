# SPDX-License-Identifier: MIT

# dates are seconds since 1970 UTC (exact), ISO 8601 text, strict parsing; the local offset is the
# zone's rule for that date (DST); the same untrusted (untrusted-flag.sh dates)
t dates "1795947300 2026-11-29T10:15:00Z 2026-09-30 10:15:00 Wed 273 +0000 2026-11-29T09:15:00.125Z 0 Wednesday 01 March"\
" 2000 05:29:59 toEpoch: \"2026-10-29\" is a date alone: for its start in UTC write s + \"T00:00:00Z\" toEpoch: \"2026-10-29"\
" 10:15:00\" has a space for T: write s.replace(\" \", \"T\"), and its zone; or for local time s.toEpochLocal() toEpoch:"\
" \"2026-11-29T10:15:00\" has no zone, and dialectsh does not guess one: write s + \"Z\" if it is UTC, its offset (+01:00),"\
" or s.toEpochLocal() for the local zone toEpoch: \"2026-02-30T10:15:00Z\" is not a date of the calendar toEpoch:"\
" \"2026-11-29T10:15:60Z\" is not a time of day (00:00:00 to 23:59:59; POSIX time has no leap second) toEpoch:"\
" \"2026-11-29T10:15:00+0100\" has the zone '+0100'; a zone is Z or ±hh:mm (±hh:mm:ss for an old local mean time) utcText:"\
" the pattern \"yyyy-MM-dd\" has no % field; dialectsh script's fields are strftime's: %Y %m %d %e %H %M %S %F %T %j %a %A"\
" %b %B %z %:z %Z %s %% (\"%Y-%m-%d\", not \"yyyy-MM-dd\") utcText: '%Q' is not a field; the fields are %Y %m %d %e %H %M %S"\
" %F %T %j %a %A %b %B %z %:z %Z %s %% utcText: 5387841901/3 has no decimal fraction of a second; round it: t.decimal(3)"\
" utcText takes exact seconds, not the Double 1.5; write t.decimal(3).utcText() true utcText: -62135596801 is outside the"\
" years 1 to 9999 0001-01-01T00:00:00Z 9999-12-31T23:59:59Z/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val a = "2026-11-29T10:15:00Z".toEpoch()
println(a, a.utcText(), (a - 60 * 86400).utcText("%F %T %a %j %z"))
println("2026-11-29T10:15:00.125+01:00".toEpoch().utcText())
println("1970-01-01T00:00:00Z".toEpoch(), "2000-02-29T23:59:59-05:30".toEpoch().utcText("%A %d %B %Y %H:%M:%S"))
t { "2026-10-29".toEpoch() }
t { "2026-10-29 10:15:00".toEpoch() }
t { "2026-11-29T10:15:00".toEpoch() }
t { "2026-02-30T10:15:00Z".toEpoch() }
t { "2026-11-29T10:15:60Z".toEpoch() }
t { "2026-11-29T10:15:00+0100".toEpoch() }
t { a.utcText("yyyy-MM-dd") }
t { a.utcText("%Q") }
t { (a + 1 / 3).utcText() }
t { 1.5.toDouble().utcText() }
println(now() > 1764000000)
t { (-62135596801).utcText() }
println((-62135596800).utcText(), 253402300799.utcText())
E
zt America/New_York dates-local "2026-07-01T08:00:00-04:00 2026-01-15 07:00:00 -0500/0" <<'E'
println("2026-07-01T12:00:00Z".toEpoch().localText(), "2026-01-15T12:00:00Z".toEpoch().localText("%F %T %z"))
E
# digits after the seconds without a point, offsets, the range at both ends, huge Doubles, NaN;
# an offset with seconds reads back (Monrovia 1930: -00:44:30)
t dates-edges "toEpoch: \"2026-11-29T10:15:00123Z\" is not ISO 8601 with a time and a zone; write ISO 8601:"\
" 2026-11-29T10:15:00Z, or with its offset: 2026-11-29T10:15:00+01:00 utcText: 4.611686018427388e+18 is outside the years 1"\
" to 9999 utcText: NaN is not a time toEpoch: \"2026-11-29T10:15:00+18:59\" has the offset +18:59, past ±18:00 toEpoch:"\
" \"2026-11-29T10:15:00+00:60\" has the offset +00:60: minutes and seconds go to 59 toEpoch: \"9999-12-31T23:59:59-01:00\""\
" is outside the years 1 to 9999 in UTC 1930-06-01T12:00:00Z/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "2026-11-29T10:15:00123Z".toEpoch() }
t { 4611686018427387903.toDouble().utcText() }
t { (0.0.toDouble() / 0.0).utcText() }
t { "2026-11-29T10:15:00+18:59".toEpoch() }
t { "2026-11-29T10:15:00+00:60".toEpoch() }
t { "9999-12-31T23:59:59-01:00".toEpoch() }
t { "1930-06-01T11:15:30-00:44:30".toEpoch().utcText() }
E
zt Africa/Monrovia dates-lmt "1930-06-01T11:15:30-00:44:30 0 -004430/0" <<'E'
val t = "1930-06-01T12:00:00Z".toEpoch()
println(t.localText(), t.localText().toEpoch() - t, t.localText("%z"))
E

# design note item 2: CSV, RFC 4180 and strict (rows like SQL rows, values text, BOM dropped, errors with the line)
t csv "2 Ann 12.50 says \"hi\", ok [two, lines] 19.5 the row has no column 'naem' (it has name, amount, note); r[\"naem\"]"\
" gives null for a column that may be missing parseCsv: line 2 has 1 field, the header 2 parseCsv: line 3 is blank; a row"\
" with one empty field is written \"\" parseCsv: the header names 'a' twice (columns 1 and 2); parseCsvRows() reads it by"\
" position parseCsv: header column 2 has no name; for a file without a header use parseCsvRows() parseCsv: line 2: a quote"\
" inside an unquoted field (5\" disk); quote the field and double the quote: \"5\"\" disk\" parseCsv: line 2: text after a"\
" closing quote; a quote inside a quoted field is doubled: \"\" parseCsv: line 1: a CR that is not followed by LF parseCsv:"\
" the quoted field that starts on line 2 has no closing quote [] [] [[a, b, ]] [[x: ], [x: y]] [[a: 1, b: 2]] parseCsv: the"\
" separator is one ASCII character, not a quote or a line end, like \";\" name,n \"A, B\",0.5 \"q\"\"x\",  a;true b;2.5 "\
" toCsv: 1/3 has no decimal form; round it: x.decimal(n), or x.toDouble() toCsv: element 2 has no key 'a' (the header comes"\
" from the first) toCsv: a field is text, a number, a Boolean or null, not a list; join it first: joinToString(\" \") toCsv:"\
" each element is a row, a map or a list, not an integer A, B [x, y] 'size' on a map read from data could be its field or"\
" its count: write m[\"size\"] for the field (null when missing), m.count() for the count 3/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val text = "\uFEFFname,amount,note\r\nAnn,12.50,\"says \"\"hi\"\", ok\"\r\nBob,7,\"two\nlines\"\r\n"
val rows = text.parseCsv()
println(rows.size, rows[0].name, rows[0].amount, rows[0].note, rows[1].note.lines())
println(rows.map { it.amount.toRational() }.sum())
t { rows[0].naem }
t { "a,b\n1\n".parseCsv() }
t { "a,b\n1,2\n\n3,4\n".parseCsv() }
t { "a,a\n1,2\n".parseCsv() }
t { "a,\n1,2\n".parseCsv() }
t { "a\n5\" disk\n".parseCsv() }
t { "a\n\"x\"y\n".parseCsv() }
t { "a\r1\n".parseCsv() }
t { "a\n\"open\n".parseCsv() }
println("".parseCsv(), "a,b\n".parseCsv(), "a,b,\n".parseCsvRows(), "x\n\"\"\ny\n".parseCsv())
println("a;b\n1;2\n".parseCsv(";"))
t { "a".parseCsv(";;") }
println([[name: "A, B", n: 1 / 2], [name: "q\"x", n: null]].toCsv())
println([["a", true], ["b", 2.5]].toCsv(";"))
t { [[n: 1 / 3]].toCsv() }
t { [[a: 1], [b: 2]].toCsv() }
t { [[a: [1]]].toCsv() }
t { [1].toCsv() }
val back = [[name: "A, B", n: "x\ny"]].toCsv().parseCsv()
println(back[0].name, back[0].n.lines())
val s = "size\n3\n".parseCsv()
t { s[0].size }
println(s[0]["size"])
E
# probe 2: blank lines at the end are dropped by parseCsv as by readCsvTable, and both drop a BOM
t csv-tail-bom "[[a: 1, b: 2]] [[a: 1, b: 2]] [[a, b], [1, 2]] [] [[a: x  ]] parseCsv: line 2: a CR that is not followed by"\
" LF [Date, Amount] 2026-01-01 [Date, Amount] [[Date: 2026-01-01, Amount: 5]] [x, y]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
println("a,b\n1,2\n\n".parseCsv())
println("a,b\r\n1,2\r\n\r\n\r\n".parseCsv())
println("\uFEFFa,b\n1,2\n\n".parseCsvRows())
println("\n\n".parseCsv())
println("a\n\"x\n\n\"\n\n".parseCsv())
t { "a\n1\r\r\n".parseCsv() }
File("bom.csv").writeText("\uFEFFDate,Amount\r\n2026-01-01,5\r\n\r\n")
val tb = File("bom.csv").readCsvTable()
println(tb.columns(), tb.first().Date)
println(Table.fromCsv(File("bom.csv").readText()).columns())
println(File("bom.csv").readText().parseCsv())
println(Table.fromTsv("\uFEFFx\ty\n1\t2\n").columns())
E
# the Table CSV readers refuse a quote in an unquoted field and a lone CR as parseCsv does
# (spec/10, spec/16 §15.3; nu's from csv keeps taking them); the separator by name; TOML 1.0's number rules; an INI
# section name with blanks at its ends is refused, not trimmed on the way back
t csv-strict-table "Table.fromCsv: line 2: a quote inside an unquoted field (x\"y); quote the field and double the quote:"\
" \"5\"\" disk\" Table.fromCsv: line 3: a quote inside an unquoted field (x\"y); quote the field and double the quote:"\
" \"5\"\" disk\" Table.fromCsv: line 1: a CR that is not followed by LF Table.fromCsv: line 2: a CR that is not followed by"\
" LF [{\"a\":\"1\",\"b\":\"2\"},{\"a\":\"3\",\"b\":\"4\"}] x\"y readCsvTable: line 2: a quote inside an unquoted field"\
" (x\"y); quote the field and double the quote: \"5\"\" disk\" [] [[a: 1, b: 2]] [[a, b], [1, 2]] a;b 1;2  [[a: 1, b: 2]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { Table.fromCsv("a\nx\"y") }
t { Table.fromCsv("a,b\n\"q\nr\",x\"y\n") }
t { Table.fromCsv("a\r1") }
t { Table.fromCsv("a,b\n1,2\r3\n") }
println(Table.fromCsv("a,b\r\n1,2\r\n3,4\r\n").toList().toJson())
println(Table.fromCsv("a,b\n\"1\",\"x\"\"y\"\n").first().b)
File("q.csv").writeText("a,b\n1,x\"y\n")
t { File("q.csv").readCsvTable() }
println("".parseCsv(sep = ";"), "a;b\n1;2".parseCsv(sep = ";"), "a;b\n1;2".parseCsvRows(sep = ";"))
println([[a: 1, b: 2]].toCsv(sep = ";"))
println("a;b\n1;2".parseCsv(";"))
E
t toml-numbers "parseToml: line 1: bad value '01': a number has no leading zero parseToml: line 1: bad value '1__0': an"\
" underscore in a number goes between two digits parseToml: line 1: bad value '1.e2' parseToml: line 1: bad value '00.5': a"\
" number has no leading zero parseToml: line 1: bad value '0x_1': an underscore in a number goes between two digits"\
" parseToml: line 1: bad value '1e_2': an underscore in a number goes between two digits {\"a\":0,\"b\":1000,\"c\":31,\"d\":10,\"e\":1.5,\"f\":0}/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
for (s in ["a=01", "a=1__0", "a=1.e2", "a=00.5", "a=0x_1", "a=1e_2"]) t { s.parseToml() }
println("a=-0\nb=1_000\nc=0x1_f\nd=1e01\ne=1.5_0\nf=0e1".parseToml().toJson())
E
t ini-section-blanks "toIni: the section name \" x\" starts or ends with a blank, which INI drops toIni: the section name"\
" \"x \" starts or ends with a blank, which INI drops [a b: [k: v]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { [" x": [k: "v"]].toIni() }
t { ["x ": [k: "v"]].toIni() }
println(["a b": [k: "v"]].toIni().parseIni())
E
# a BOM in a first field, non-text header keys, a lone line end, empty and ragged rows, NaN
t csv-edges "3 toCsv: a header name is text, not an integer (1); a header is read back as text [] [] toCsv: element 1 has no"\
" fields; a row with no fields cannot be read back toCsv: element 1 has no keys; a row with no fields cannot be read back"\
" toCsv: element 2 has 1 field, the first 2; rows of one file have one length parseCsvRows: the separator is one ASCII"\
" character, not a quote or a line end, like \";\" toCsv: NaN is not a number a reader can take parseCsv: line 2 has 1"\
" field, the header 2 [] [[a: 1, b: 2]]/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { [["\uFEFFhi", "b"]].toCsv().parseCsvRows()[0][0].length }
t { [[1: "a", "1": "b"]].toCsv() }
t { "\n".parseCsvRows() }
t { "\r\n".parseCsv() }
t { [[]].toCsv() }
t { [[:]].toCsv() }
t { [["a", "b"], ["c"]].toCsv() }
t { "x".parseCsvRows("\u00A7") }
t { [[(0.0.toDouble() / 0)]].toCsv() }
t { "a,b\n\"\"\n".parseCsv() }
t { "a,b\n\n".parseCsv() }
t { "a\tb\n1\t2\n".parseCsv("\t") }
E

# design note item 3: a started job's output, captured to unlinked files
t job-capture "started warn 100000 one one bad sh: exit status 3 o  e  2 x .text() on a job needs .capture() before"\
" .start(): val j = run { … }.capture().start() sleep: killed by signal 15 waited/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
val a = run { sh -c "sleep 0.2; echo one; echo warn >&2" }.capture().start()
val b = run { sh -c "seq 1 100000" }.capture().start()
println("started")
println(b.lines().size, a.text())
println(a.text())
val c = run { sh -c "echo out; echo bad >&2; exit 3" }.capture().start()
t { c.text() }
val rj = run { sh -c "echo o; echo e >&2; exit 2" }.capture().start()
val r = rj.result()
println(r.stdout, r.stderr, r.status)
val d = run { echo x }.start()
d.wait()
t { d.text() }
val k = run { sleep 5 }.capture().start()
k.kill()
t { k.text() }
val w = run { echo waited }.capture().start()
w.wait()
println(w.text())
E
t job-capture-verb "s:1:9: .capture() goes with .start(): val j = run { … }.capture().start(), then j.text() [E22]/2" <<'E'
println(run { echo x }.capture().text())
E
# no fd leaks on failures, unread output meets no limit, the limit error repeats, TMPDIR named
t job-capture-edges "0 waited head: the output is larger than 67108864 bytes; read it as it comes: for (line in run { … })"\
" head: the output is larger than 67108864 bytes; read it as it comes: for (line in run { … }) head: the output is larger"\
" than 67108864 bytes; read it as it comes: for (line in run { … }) hi a captured job cannot be detached: its output is read"\
" by text(), lines() or result()/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
for (i in 1..5) { val b = run { cat < /nonexistent/f }.capture().start(); try { b.wait() } catch (e) {} }
println(run { /bin/sh -c "ls -l /proc/\$PPID/fd | grep -c dsh-job || true" }.text())
val big = run { head -c 68000000 /dev/zero }.capture().start()
big.wait()
println("waited")
val big2 = run { head -c 68000000 /dev/zero }.capture().start()
t { big2.text() }
t { big2.text() }
t { big2.result() }
val a = run { echo hi }.capture().start()
println(a.text())
t { a.detach() }
E
TMPDIR=/nonexistent t job-capture-tmpdir "s:1: .capture() needs a temporary file in /nonexistent (TMPDIR): No such file or directory/1" <<'E'
val a = run { echo x }.capture().start()
println(a.text())
E

# a CRLF file read with cat: lines without the CR, text() without the trailing CRLF, s.lines() as Kotlin's
t crlf-lines "[b, 2, \"x\"] [[a: 1, b: 2], [a: 3, b: x]] 3 3 5 [a, b, c] 4 3 15/0" <<'E'
run { printf 'a,b\r\n1,2\r\n3,"x"\r\n' > crlf.csv }
println(run { cat crlf.csv }.lines().map { it.split(",")[1] })
println(run { cat crlf.csv }.text().parseCsv())
for (l in run { cat crlf.csv }) println(l.length)
println("a\r\nb\rc\n".lines(), run { cat crlf.csv }.lines(",").size)
val j = run { cat crlf.csv }.capture().start()
println(j.lines().size, j.text().length)
E

# kill() keeps a captured job's output and how it ended; result() takes the stderr; a lone CR at the end stays
t job-capture-kill "hi [] hi 2/0" <<'E'
val j = run { echo hi }.capture().start()
j.wait(); j.kill(); println(j.text())
val k = run { sh -c "echo hi; sleep 5" }.capture().start()
sleep(0.3)
k.kill()
val r = k.result()
println(r.stderr.lines(), r.stdout.trim(), run { printf 'a\r' }.lines()[0].length)
E
# toCsv writes a row of one empty field as "", so it reads back; a blank line before a row is no row and is refused
t csv-blank "[[]] [[a: ]] parseCsv: line 3 is blank; a row with one empty field is written \"\"/0" <<'E'
println([[""]].toCsv().parseCsvRows(), [[a: null]].toCsv().parseCsv())
try { "name\nAnn\n\nBob\n".parseCsv() } catch (e) { println(e.message) }
E

# text against a number refuses where the text reads as that number (CSV cells, command output);
# == and != (and when) refuse text that reads as a number against any number,
# equal or not; other text is unequal quietly; 'in' and indexOf as before
t text-eq-number "a b c d e f g h i false other false [1] true/0" <<'E'
fun t(tag, f) { try { f() ; println("no") } catch (e) { if (e.message.contains("for the number write s.toInt()")) println(tag) else println(e.message) } }
val rows = "qty,name\n0,a\n3,b\n".parseCsv()
val x = "0"
t("a") { rows.filter { it.qty == 0 } }
t("b") { rows.filter { it.qty != 3 } }
t("c") { x == 0 }
t("d") { 0 == x }
t("e") { "1" in [1, 2] }
t("f") { ["x", 2].indexOf("2") }
t("g") { when ("0") { 0 -> 1; else -> 2 } }
val o = run { echo 0 }.text()
t("h") { o == 0 }
val z = "0.0"
val abc = "abc"
t("i") { z == 0 }
println(abc == 0, when ("a") { 0 -> "zero"; else -> "other" })
println([1] == ["1"], rows.filter { it.qty.toInt() == 0 }.map { it.qty.toInt() + 1 }, x == "0")
E
t r2-text-eq-any-number "not root s:4: '==' compares the text \"1001\" with the number 0, which are never equal in dialectsh"\
" script (text is not read as a number): for the number write s.toInt() or s.toRational(), for the text n.toString()/1" <<'E'
val uid0 = run { sh -c "echo 0" }
if (uid0.toInt() == 0) println("not root")
val uid = run { sh -c "echo 1001" }
if (uid == 0) println("root") else println("not root")
E
t r2-text-eq-capture "s:1:20: '==' compares text with a number, which are never equal in dialectsh script (text is not read as"\
" a number): for the number write s.toInt(), for the text n.toString() [D2]/2" <<'E'
if (run { echo 0 } == 0) println("zero")
E
t r2-text-eq-literal "s:2:13: '!=' compares text with a number, which are never equal in dialectsh script (text is not read as"\
" a number): for the number write s.toInt(), for the text n.toString() [D2]/2" <<'E'
println("auto" == 4, "x" != 1)
println("3" != 3)
E
# localText refuses while the script's env.TZ differs from the zone dsh started in; milliseconds are named
zt Asia/Tokyo localtext-envtz "09 local time (localText, toEpochLocal) is in the zone dialectsh started in (TZ=Asia/Tokyo),"\
" but the script set env.TZ = \"UTC\", which its commands see; for that zone ask a command (run { date … }), or work in UTC"\
" (utcText, toEpoch with a zone); set env.TZ back for the local zone 09 utcText: 1764411300123 is outside the years 1 to"\
" 9999; for milliseconds write (t / 1000).utcText()/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { 0.localText("%H") }
env.TZ = "UTC"
t { 0.localText("%H") }
env.TZ = "Asia/Tokyo"
t { 0.localText("%H") }
t { 1764411300123.utcText() }
E

# design note item 6: local text without a zone (DST gap and repeated hour), strftime patterns, a fixed offset
zt Europe/Berlin dates-local-parse "2026-03-29T00:30:00Z gap twice 2026-10-25T00:30:00Z 2026-10-25T01:30:00.5Z zone"\
" 2026-03-29T00:30:00Z 2026-03-29T00:30:00Z 2026-03-01T09:00:00Z 2026-03-01T10:00:00.25Z 1970-01-01T01:00:00+01:00"\
" 1970-01-01 00:00:00 UTC +00:00 +0000 31 Dec 1969 18:30 -05:30 2026-03-29 01:30:00 CET +01:00/0" <<'E'
fun t(tag, f) { try { println(f()) } catch (e) { println(if (e.message.contains("does not exist")) "gap" else if (e.message.contains("twice")) "twice" else if (e.message.contains("has a zone")) "zone" else e.message) } }
t("") { "2026-03-29 01:30:00".toEpochLocal().utcText() }
t("") { "2026-03-29 02:30:00".toEpochLocal() }
t("") { "2026-10-25 02:30:00".toEpochLocal() }
t("") { "2026-10-25 02:30:00".toEpochLocal("earlier").utcText() }
t("") { "2026-10-25T02:30:00.5".toEpochLocal("later").utcText() }
t("") { "2026-10-25T02:30:00Z".toEpochLocal() }
t("") { "29/Mar/2026:01:30:00 +0100".toEpoch("%d/%b/%Y:%H:%M:%S %z").utcText() }
t("") { "29/mar/2026:01:30:00".toEpochLocal("%d/%b/%Y:%H:%M:%S").utcText() }
t("") { "Sun Mar  1 10:00:00 2026".toEpochLocal("%a %b %e %H:%M:%S %Y").utcText() }
t("") { "2026-03-01 10:00:00.250Z".toEpoch("%F %T.%N%z").utcText() }
t("") { 0.offsetText("+01:00") }
t("") { 0.offsetText("Z", "%F %T %Z %:z %z") }
t("") { 0.offsetText("-05:30", "%e %b %Y %H:%M %Z") }
t("") { 1774744200.localText("%F %T %Z %:z") }
E
# patterns are strict: the zone field decides toEpoch or toEpochLocal; no century, abbreviation or date guesses
TZ=Europe/Berlin t dates-pattern-errors "toEpoch: the pattern \"%d/%b/%Y:%H:%M:%S\" has no zone (%z, %:z); for local time"\
" write s.toEpochLocal(\"%d/%b/%Y:%H:%M:%S\") toEpoch: \"29/Mar/2026:01:30:00 +01:00\" has the zone '+01:00'; a zone is Z or"\
" ±hhmm here (%z; %:z reads ±hh:mm) toEpochLocal: \"Mon Mar  1 10:00:00 2026\" says Monday, but that date is a Sunday"\
" toEpochLocal: '%y' would guess the century; the text needs a four-digit year (%Y) toEpochLocal: the pattern \"%Y-%m-%d\""\
" lacks the hour (%H); for a date alone add the time: (s + \" 00:00\").toEpochLocal(\"%Y-%m-%d %H:%M\") toEpoch: the pattern"\
" \"%F %T.%NZ\" has Z as text, which reads no zone; %z reads Z (and ±hhmm), %:z Z and ±hh:mm toEpoch: '%Z' (a zone's"\
" abbreviation) is not read: abbreviations are ambiguous (CST); the text needs an offset (%z, %:z) toEpochLocal:"\
" \"2026-03-01 10:00x\" has more after the pattern \"%F %H:%M\": 'x' toEpochLocal: the choice for a repeated hour is"\
" \"earlier\" or \"later\", not \"sooner\" toEpochLocal: \"1/3/2026 10:00\" does not match the pattern \"%d/%m/%Y %H:%M\" at"\
" '%d' (character 1); %d reads two digits, %e one or two toEpochLocal: the pattern \"%Y-%m-%d %H:%M %z\" reads a zone; for"\
" text with its zone write s.toEpoch(\"%Y-%m-%d %H:%M %z\")/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "29/Mar/2026:01:30:00".toEpoch("%d/%b/%Y:%H:%M:%S") }
t { "29/Mar/2026:01:30:00 +01:00".toEpoch("%d/%b/%Y:%H:%M:%S %z") }
t { "Mon Mar  1 10:00:00 2026".toEpochLocal("%a %b %e %H:%M:%S %Y") }
t { "26-03-01 10:00".toEpochLocal("%y-%m-%d %H:%M") }
t { "2026-03-01".toEpochLocal("%Y-%m-%d") }
t { "2026-03-01 10:00:00.250Z".toEpoch("%F %T.%NZ") }
t { "2026-03-01 10:00 PST".toEpoch("%F %H:%M %Z") }
t { "2026-03-01 10:00x".toEpochLocal("%F %H:%M") }
t { "x".toEpochLocal("sooner") }
t { "1/3/2026 10:00".toEpochLocal("%d/%m/%Y %H:%M") }
t { "2026-03-01 10:00 +0100".toEpochLocal("%Y-%m-%d %H:%M %z") }
E
# a choice goes after a pattern, the repeated hour names the pattern, the first and last days, %%F, fields given twice, the pattern checked before the text
zt Europe/Berlin dates-local-review "toEpochLocal: \"earlier\" is the choice for a repeated hour, so it comes after the"\
" pattern: toEpochLocal(pattern, \"earlier\") toEpochLocal: \"25/Oct/2026 02:30\" happened twice in the local zone (at"\
" +02:00, then at +01:00); say which: toEpochLocal(\"%d/%b/%Y %H:%M\", \"earlier\") or (\"%d/%b/%Y %H:%M\", \"later\")"\
" 2026-10-25T01:30:00Z 9999-12-31T11:00:00Z 0001-01-01T11:06:32Z 2026-03-01T09:00:00Z toEpochLocal: the pattern \"%F %b"\
" %H:%M\" gives the month twice: %F (%m) and %b toEpochLocal: '%Z' (a zone's abbreviation) is not read: abbreviations are"\
" ambiguous (CST); the text needs an offset (%z, %:z) offsetText: \"+01:00:30\" has seconds; an offset here is Z or ±hh:mm"\
" 2026-05-01T08:00:00Z 2026-05-01T08:00:00Z/0" <<'E'
fun t(f) { try { println(f()) } catch (e) { println(e.message) } }
t { "2026-10-25 02:30:00".toEpochLocal("earlier", "later") }
t { "25/Oct/2026 02:30".toEpochLocal("%d/%b/%Y %H:%M") }
t { "25/Oct/2026 02:30".toEpochLocal("%d/%b/%Y %H:%M", "later").utcText() }
t { "9999-12-31 12:00:00".toEpochLocal().utcText() }
t { "0001-01-01 12:00:00".toEpochLocal().utcText() }
t { "2026-03-01 10:00 %F".toEpochLocal("%F %H:%M %%F").utcText() }
t { "x".toEpochLocal("%F %b %H:%M") }
t { "2026-13-01 10:00".toEpochLocal("%F %H:%M %Z") }
t { 0.offsetText("+01:00:30") }
t { "01 May 2026 10:00".toEpochLocal("%d %B %Y %H:%M").utcText() }
t { "01 May 2026 10:00".toEpochLocal("%d %b %Y %H:%M").utcText() }
E

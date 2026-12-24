# SPDX-License-Identifier: MIT

# sql { }: SQLite
t sql-select "[[a: 1, b: x]]/0" <<'E'
println(sql { select 1 as a, 'x' as b })
E
t sql-params "[[v: 3, s: it's]]/0" <<'E'
val n = 3
val s = "it's"
println(sql { select $n as v, ${s} as s })
E
t sql-injection "1 [[n: 2]]/0" <<'E'
val evil = "x'); drop table t; --"
sql {
  create table t(a);
  insert into t values ($evil);
}
println(sql { select count(*) as n from t }[0].n)
sql { insert into t values ('ok') }
println(sql { select count(*) as n from t })
E
t sql-db "2 a,b/0" <<'E'
val db = sqlite.memory()
sql(db) { create table p(name text) }
for (n in ["a", "b"]) sql(db) { insert into p values ($n) }
val rows = sql(db) { select name from p order by name }
println(rows.size, rows.map { it.name }.joinToString(","))
E
t sql-error-line "s:4: sql: no such column: nope/1" <<'E'
sql {
  create table t(a);
  select a,
    nope from t
}
E
t sql-incomplete "s:4: sql: incomplete input/1" <<'E'
sql {
  create table t(a);
  insert into t values (1);
  select a from
}
E
t sql-quotes "[[x: a}b, y: 1]]/0" <<'E'
println(sql { select 'a}b' as x, /* } */ 1 as y -- }
})
E
t sql-own-params "s:1:14: the block binds its own parameters: write \$name or \${ expression } [S3]/2" <<'E'
sql { select ? }
E
t sql-attach "s:1: sql: not authorized/1" <<'E'
sql { attach database '/tmp/x.db' as x }
E
t sql-null "[[a: null, b: 2]] true/0" <<'E'
val r = sql { select null as a, 2 as b }
println(r, r[0].a == null)
E
t sql-file "1/0" <<'E'
val db = sqlite.open("f.db")
sql(db) { create table if not exists t(a); insert into t values (1) }
db.close()
println(sql(sqlite.open("f.db", "r")) { select count(*) as n from t }[0].n)
E
t sql-list-param "s:2: sql: a list cannot be a parameter; a list is a parameter only as the whole of an IN list: x in (\$xs)/1" <<'E'
val l = [1]
sql { select $l }
E
# SQLite calls back into the script (spec/16 §6.7 "Callbacks"): functions, aggregates, window functions, collations
t sql-callbacks "[a: 42, b: 0.2] 1 2.5 x 0aff [t: blob, n: 3, y: 1] [s: 10, m: 2.5] [s: 0, m: null] [6, 4] [1, 3, 5, 7]"\
" [c, b, a] sql: no such function: twice/0" <<'E'
val db = sqlite.memory()
db.function("twice", 1, true) { x -> x * 2 }
println(sql(db) { select twice(21) as a, twice(0.1) as b }.one())
db.function("show", 4) { a, b, c, d -> "$a $b $c ${d.toHex()}" }
println(sql(db) { select show(1, 2.5, 'x', x'0aff') as s }.scalar())
db.function("mk", 0) { Bytes.of(1, 2, 3) }
db.function("yes", 0) { true }
println(sql(db) { select typeof(mk()) as t, length(mk()) as n, yes() as y }.one())
sql(db) { create table t(a integer) }
sql(db) { insert into t values (1), (2), (3), (4) }
db.aggregate("total2", 1, 0) { acc, x -> acc + x }
db.aggregate("avg2", 1, [0, 0], { acc, x -> [acc[0] + x, acc[1] + 1] }) { acc -> if (acc[1] == 0) null else acc[0] / acc[1] }
println(sql(db) { select total2(a) as s, avg2(a) as m from t }.one(), sql(db) { select total2(a) as s, avg2(a) as m from t where a > 9 }.one())
println(sql(db) { select a % 2 as k, total2(a) as s from t group by k order by k }.map { it.s })
db.window("wsum", 1, 0, { acc, x -> acc + x }, { acc, x -> acc - x })
println(sql(db) { select wsum(a) over (order by a rows between 1 preceding and current row) as w from t }.map { it.w })
db.collation("rev") { a, b -> b.compareTo(a) }
println(sql(db) { select x from (select 'b' as x union all select 'a' union all select 'c') order by x collate rev }.map { it.x })
db.function("twice", 1, null)
try { sql(db) { select twice(2) } } catch (e) { println(e.message) }
E
# a thrown value comes out as it was; a string error is the statement's; the connection refuses its own callback;
# the authorizer refuses more, never ATTACH less; progress interrupts; trace; backup
t sql-callback-errors "caught [code: 7] sql: s:4: index 5 is out of range (size 1) sql: the database is in use by one of its own callbacks (a SQL function, aggregate,"\
" collation, authorizer, progress handler or trace); use a second connection 42 sql: s:12: db.function map gave a map;"\
" it gives text, a number, a Boolean, Bytes or null"\
" caught no order sql: not authorized sql: not authorized null sql: interrupted 3 [ select 5 as five, 'it''s' as s ] 5 true/0" <<'E'
val db = sqlite.memory()
db.function("boom", 0) { throw [code: 7] }
try { sql(db) { select boom() } } catch (e) { println("caught", e) }
db.function("bad", 0) { [1][5] }
try { sql(db) { select bad() } } catch (e) { println(e.message) }
db.function("again", 0) { sql(db) { select 1 }.scalar() }
try { sql(db) { select again() } } catch (e) { println(e.message) }
val other = sqlite.memory()
db.function("other", 0) { sql(other) { select 40 + 2 }.scalar() }
println(sql(db) { select other() }.scalar())
db.function("map", 0) { [a: 1] }
try { sql(db) { select map() } } catch (e) { println(e.message) }
db.collation("cmpfail") { a, b -> throw "no order" }
try { sql(db) { select x from (select 'b' as x union all select 'a') order by x collate cmpfail } } catch (e) { println("caught", e) }
db.authorizer { action, a, b, d, tr -> action != "delete" }
sql(db) { create table t(a) }
try { sql(db) { delete from t } } catch (e) { println(e.message) }
try { sql(db) { attach 'y.db' as y } } catch (e) { println(e.message) }
db.authorizer { action, a, b, d, tr -> if (action == "read" && b == "a") "ignore" else true }
sql(db) { insert into t values (5) }
println(sql(db) { select a from t }.scalar())
db.authorizer(null)
var n = 0
db.progress(100) { n += 1; n >= 3 }
try { sql(db) { with recursive c(i) as (select 1 union all select i + 1 from c limit 1000000) select count(*) from c } } catch (e) { println(e.message, n) }
db.progress(0)
val tr = []
db.trace { s -> tr.add(s) }
sql(db) { select ${5} as five, ${"it's"} as s }
db.trace(null)
println(tr)
val d2 = sqlite.memory()
var steps = 0
db.backup(d2, 1) { rem, tot -> steps += 1 }
println(sql(d2) { select a from t }.scalar(), steps > 0)
E
# after an error that SQLite cannot be told of, no other callback runs the script until the statement has ended
t sql-callback-failed "caught later 0 [f(1): 1] 1/0" <<'E'
val db = sqlite.memory()
var calls = 0
db.function("f", 1) { x -> calls += 1; x }
db.trace { s -> throw "later" }
try { sql(db) { select f(1), f(2) } } catch (e) { println("caught", e, calls) }
db.trace(null)
println(sql(db) { select f(1) }.one(), calls)
E
# a collation that throws while a statement with returning is read in part: only its own statement is undone, the rows
# left are still read, and the script's rollback takes back all of its transaction
t sql-collation-returning "caught boom row two true caught boom row three true [mine, two, three, after] [a] []/0" <<'E'
val db = sqlite.memory()
var bad = false
db.collation("k") { a, b -> if (bad) throw "boom"; a.compareTo(b) }
sql(db) { create table u(a text collate k primary key); insert into u values ('a'); create table o(x) }
sql(db) { begin }
sql(db) { insert into o values ('mine') }
for (r in sql(db) { insert into o values ('two'), ('three') returning x }) {
  bad = true
  try { sql(db) { insert into u values ('b') } } catch (e) { println("caught", e) }
  bad = false
  println("row", r.x, db.inTransaction)
}
sql(db) { insert into o values ('after') }
println(sql(db) { select x from o }.map { it.x })
println(sql(db) { select a from u }.map { it.a })
sql(db) { rollback }
println(sql(db) { select x from o }.map { it.x })
E
# a signal taken inside a SQL function ends the script as anywhere else; the connection works in the finally
t sql-callback-signal "fin 2 onExit 143 SIGTERM/143" <<'E'
onExit { e -> println("onExit", e.status, e.signal) }
val db = sqlite.memory()
db.function("die", 0) { run { /bin/sh -c 'kill -TERM $PPID; sleep 5' }; 1 }
try { sql(db) { select die() }; println("not reached") } catch (e) { println("caught") } finally { println("fin", sql(db) { select 2 }.scalar()) }
E
# the authorizer's refusal keeps SQLite's message: a column read names the column
t sql-authorizer-column "sql: access to t.secret is prohibited sql: not authorized [[a: null]]/0" <<'E'
val db = sqlite.memory()
sql(db) { create table t(a, secret); insert into t values (1, 2) }
db.authorizer { action, a, b, d, tr -> if (b == "secret") false else if (action == "delete") false else true }
try { sql(db) { select secret from t } } catch (e) { println(e.message) }
try { sql(db) { delete from t } } catch (e) { println(e.message) }
db.authorizer { action, a, b, d, tr -> if (action == "read") "ignore" else true }
println(sql(db) { select a from t })
E
# a block that ends its own transaction: the error names the line of db.transaction, uncaught too
t sql-tx-self-commit "s:3: db.transaction: the block ended the transaction itself (COMMIT or ROLLBACK in sql { }); the block"\
" commits when it ends and rolls back on an error: throw to roll back/1" <<'E'
val db = sqlite.memory()
sql(db) { create table t(a) }
db.transaction {
  sql(db) { insert into t values (1) }
  sql(db) { commit }
}
E
# an IN list is one JSON text: text that is not UTF-8 is refused naming the element; bound alone it is TEXT as before
t sql-in-not-utf8 "[[n: 2]] sql: IN ( ): element 1 is text that is not UTF-8, which the list (one JSON text) cannot carry;"\
" bind it alone (x = \$v), or convert it first [[v: 1]]/0" <<'E'
val bad = "a" + Bytes.of(255).toText()
println(sql { select length($bad) as n })
try { sql { select 1 where 1 in (${["ok", bad]}) } } catch (e) { println(e.message) }
println(sql { select 1 as v where 'é' in (${["é"]}) })
E
# scalar(): two columns of one name are two columns; a list changed after the query holds no row
t sql-scalar-columns "sql: scalar() needs exactly one column, and the row has 2, some with the same name (a); select one"\
" value, or use one() sql: scalar() needs exactly one column, and the row has 2, some with the same name (1); select one"\
" value, or use one() sql: scalar() needs a row, and the list holds an integer (it was changed after the query) sql:"\
" scalar() needs a row, and the list holds null (it was changed after the query) 7/0" <<'E'
try { sql { select 1 as a, 2 as a }.scalar() } catch (e) { println(e.message) }
try { sql { select 1, 1 }.scalar() } catch (e) { println(e.message) }
val r = sql { select 1 }; r.clear(); r.add(42)
try { r.scalar() } catch (e) { println(e.message) }
r.clear(); r.add(null)
try { r.scalar() } catch (e) { println(e.message) }
println(sql { select 7 }.scalar())
E
# two columns of one name (a join's id): one(), firstOrNull() and a loop over the rows refuse them, naming the column
# and AS; scalar() keeps its message; aliased columns pass
t sql-dup-columns "s:3: sql: one(): the query gives more than one column named \"id\", and a row holds one value per name;"\
" name them apart with AS (select a.id as a_id, b.id as b_id …) s:4: sql: firstOrNull(): the query gives more than one"\
" column named \"id\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …)"\
" s:5: sql: firstOrNull(): the query gives more than one column named \"id\", and a row holds one value per name; name them"\
" apart with AS (select a.id as a_id, b.id as b_id …) s:6: sql: a for loop over the rows: the query gives more than one"\
" column named \"x\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …) sql:"\
" scalar() needs exactly one column, and the row has 2, some with the same name (x); select one value, or use one() s:8:"\
" sql: a for loop over the rows: the query gives more than one column named \"x\", and a row holds one value per name; name"\
" them apart with AS (select a.id as a_id, b.id as b_id …) [a_id: 1, b_id: 1] [x: 1, y: 2] [x: 1, y: 2] 3 1/0" <<'E'
sql { create table a(id, n); create table b(id, m); insert into a values (1, 'x'); insert into b values (1, 'y') }
val r = sql { select 1 as x, 2 as x }
try { println(sql { select * from a join b on a.id = b.id }.one()) } catch (e) { println(e) }
try { println(sql { select a.id, b.id from a, b }.firstOrNull()) } catch (e) { println(e) }
try { println(sql { select a.id, b.id from a, b where 0 }.firstOrNull()) } catch (e) { println(e) }
try { for (x in sql { select 1 as x, 2 as x }) println(x) } catch (e) { println(e) }
try { r.scalar() } catch (e) { println(e.message) }
try { for (x in r) println(x) } catch (e) { println(e) }
println(sql { select a.id as a_id, b.id as b_id from a, b }.one())
for (x in sql { select 1 as x, 2 as y }) println(x)
println(sql { select 1 as x, 2 as y }.firstOrNull(), sql { select 3 as x }.scalar())
println(r.size)
E
# stdout and stderr are objects to ask isTty() beside stdin.isTty() and isTty(stream); a bare isTty() stays refused;
# a top-level val of either name still takes its place
t stream-istty "false false false false stdout stderr a stdout has no method 'println' false 5 5/0" <<'E'
println(stdout.isTty(), stderr.isTty(), isTty("stdout"), stdin.isTty())
println(stdout, stderr)
try { stdout.println("x") } catch (e) { println(e.message) }
fun f() = stderr.isTty()
fun g() = stdout
val stdout = run { echo 5 }.text()
println(f(), stdout, g())
E
# only the whole of an IN list takes a list: not min(…), a word that ends in "in", nor one of several values
t sql-in-slot "3 a list a list a list/0" <<'E'
val l = [1, 2, 3]
println(sql { select count(*) from (select 1 union all select 2 union all select 3) as v where 1 in
  ( $l ) or 2 IN(${l}) }.scalar())
for (f in [{ sql { select min($l) } }, { sql { select 1 where 1 in ($l, 2) } }, { sql { select 1 where 1 in ((${l})) } }]) { try { f() } catch (e) { println(e.message.substringAfter("sql: ").substringBefore(" cannot")) } }
E
# the IN slot and the name check look at SQL's tokens: a comment ending in "in" or "from" is not one
t sql-in-slot-comments "[[v: 5]] [[v: 5]] [[v: 1]] [[v: 1]] [[v: 5]] a list/0" <<'E'
val xs = [1, 2]
val one = 5
println(sql { select -- ends with in
  ($one) as v })
println(sql { select /* in */ ($one) as v })
println(sql { select 1 as v where 1 in /* c */ ($xs) })
println(sql { select 1 as v where 2 IN
  -- comment
  ( $xs ) })
println(sql { select -- from
  $one as v })
try { sql { select -- ends with in
  ($xs) } } catch (e) { println(e.message.substringAfter("sql: ").substringBefore(" cannot")) }
E

t sql-stream "r0 r1 r2 4 [x: 7]/0" <<'E'
val db = sqlite.open("t.db")
sql(db) { create table t(a, b) }
for (i in 0 until 5) sql(db) { insert into t values ($i, ${"r" + i}) }
var n = 0
for (row in sql(db) { select a, b from t order by a }) { n++; if (row.a == 3) break; print(row.b + " ") }
println(n)
sql(db) { insert into t values (5, 'after the break') }
for (row in sql(db) { create table u(x); insert into u values (7); select x from u }) println(row)
for (row in sql(db) { insert into u values (8) }) println("none")
E
t sql-stream-error "s:3: sql: no such column: nope/1" <<'E'
for (row in sql {
  create table t(a);
  select nope from t
}) println(row)
E
t sql-lock "locked 2/0" <<'E'
val a = sqlite.open("l.db")
val b = sqlite.open("l.db")
b.busyTimeout(0.05)
sql(a) { create table t(x); begin; insert into t values (1) }
try { sql(b) { insert into t values (2) } } catch (e) { println(if (e.message.endsWith("database is locked")) "locked" else e.message) }
sql(a) { commit }
sql(b) { insert into t values (2) }
println(sql(a) { select count(*) as n from t }[0].n)
E
t sql-journal-cwd "1/0" <<'E'
run { mkdir -p sub }
val db = sqlite.open("sub/j.db")
sql(db) { create table t(x); insert into t values (1) }
println(sql(sqlite.open("sub/j.db", "r")) { select count(*) as n from t }[0].n)
E
t sql-symlink "s:2: sqlite.open: sl.db: a symbolic link/1" <<'E'
run { ln -s sf.db sl.db }
sqlite.open("sl.db")
E
t sql-missing "s:1: sqlite.open: none.db: No such file or directory/1" <<'E'
sqlite.open("none.db", "rw")
E
# Ctrl-C stops a long statement: status 130 within a second of the signal. The signal comes from dialectsh's own
# timeout: the host's differs (uutils coreutils 0.10 ends 137 here, GNU coreutils 130)
. "$H/t/signals.sh"
cancel() {
  have_signals "cancel $1" || return 0
  cat > s.dsh; s=$(date +%s%N)
  $test_signals "$D" -c 'exec timeout --preserve-status -k 5 -s INT 1 "$@"' sh "$D" s.dsh </dev/null >/dev/null 2>&1
  st=$?; ms=$(( ($(date +%s%N) - s) / 1000000 ))
  if [ $st = 130 ] && [ $ms -lt 2500 ]; then echo "ok cancel $1"; else echo "BAD cancel $1: status $st after $ms ms"; bad=1; fi; }
cancel sql <<'E'
sql { with recursive c(x) as (select 1 union all select x + 1 from c) select count(*) from c }
E
cancel sql-rows <<'E'
try { for (r in sql { with recursive c(x) as (select 1 union all select x + 1 from c) select x from c }) { } } catch (e) { println("caught") }
E

# sh { }: POSIX sh islands, dialectsh's own sh
t sh-args "3 [wo rld] 1 2/0" <<'E'
val who = "wo rld"
println(sh(who, [1, 2]) { echo "$# [$1] $2 ${3}" })
E
t sh-braces "a}b}here } y/0" <<'E'
sh {
  for i in a b; do printf '%s}' "$i"; done
  cat <<END
here }
END
}
sh { case x in x) echo y;; esac # } in a comment
}
E
t sh-methods "envd 4 no/0" <<'E'
println(sh { echo "$X" }.env([X: "envd"]).text(), sh { exit 4 }.status())
if (!sh { [ -n "$1" ] }.ok()) println("no")
E
# Where a seccomp filter refuses unshare(CLONE_FILES | CLONE_FS) (some container runners), strands run as processes:
# the cases that test thread strands skip there, with the reason, rather than fail.
printf '%s\n' 'local S=R.newstate() R.cur=S S.dialect="sh" R.eval(S,"(true)") print(vp.nounshare() and "processes" or "threads")' > strands.lua
strands=$(env -u DSH_POLICY -u DSH_UNTRUSTED "$D" --dialect lua strands.lua 2>&1)
# $$ in a block is the process's pid (a real child's $PPID), in its $( ) and ( ) too; $PPID is the process's parent
if [ "$strands" = processes ]; then echo "skip sh-pid (unshare refused: a strand is a process, so a child's PPID is the strand's pid)"; else
t sh-pid "same ppid/0" <<'E'
sh { p=$(/bin/sh -c 'echo $PPID'); q=$(echo $$); r=$( (echo $$) ); [ "$$" = "$p" ] && [ "$q" = "$$" ] && [ "$r" = "$$" ] && echo same }
sh { [ "$PPID" = "$(/bin/sh -c 'cut -d" " -f4 /proc/$PPID/stat')" ] && echo ppid }
E
fi
# the script's $$ and $PPID in a block that is a process of its own (the last stage is not exec'd afresh), and a
# PPID in the block's environment does not replace them
for nu in "" 1; do ( if [ -n "$nu" ]; then export DSH_NOUNSHARE=1; else unset DSH_NOUNSHARE; fi; t "sh-pid-script${nu:+-nounshare}" "same same same/0" <<'E'
val me = "${script.pid} ${script.ppid}"
sh { [ "$$ $PPID" = "$ME" ] && echo same }.env([ME: me])
if (sh { echo "$$ $PPID" }.text() == me) println("same")
if (sh { echo "$$ $PPID" }.env([PPID: "bogus"]).text() == me) println("same")
E
exit $bad ) || bad=1; done
t sh-fail "ok s:2: sh: exit status 3/3" <<'E'
println(sh { echo ok })
sh { exit 3 }
E
t sh-syntax "s:3: sh: syntax error: \"then\" unexpected/1" <<'E'
println("not reached")
sh {
  if then
}
E
t sh-line "s:3: sh: syntax error: \"then\" unexpected/1" <<'E'
println("x")
sh { echo a
  if then; }
E

# re { }: regular expressions
t re-methods "true true false 12-34 2 7 [12-34, 12, 34] [1-2, 3-4]/0" <<'E'
val r = re { (\d+)-(\d+) }
val m = r.find("a 12-34 b")
println(r.containsMatchIn("a 12-34 b"), r.matches("12-34"), r.matches("x12-34"), m.value, m.start, m.end, m.groups, r.findAll("1-2 3-4").map { it.value })
E
t re-replace "[a, b, c] -a-b-c- fOO/0" <<'E'
println(re { \s+ }.split("a  b c"), re { x* }.replace("abc", "-"), re { o }.replace("foo", { it.value.uppercase() }))
E
t re-literal-value '^(?:a\.b)$ true false true/0' <<'E'
val dot = "a.b"
val lit = re { ^${dot}$ }
println(lit, lit.matches("a.b"), lit.matches("axb"), re { ${lit}|z }.matches("z"))
E
t re-scoped-extended "true true yes false false no true/0" <<'E'
val r = re { ((?x)a b)c }
val anchored = re { \A((?x)a b)c\z }
for (s in ["abc", "abc\n"]) println(anchored.containsMatchIn(s), r.matches(s), when (s) { r -> "yes"; else -> "no" })
println(re { a|abc }.matches("abc"))
E
t re-extended "[key = v, key, v] true/0" <<'E'
val kv = re {
  ^ (\w+)     # a key }
  \s* = \s*
  (.*) $
}
println(kv.find("key = v").groups, re { a{2} [}] }.matches("aa }"))
E
t re-bad "s:2: re: missing closing parenthesis (at 3)/1" <<'E'
println("not reached")
val r = re { a(b }
E
t re-no-args "s:1:11: 're' takes no arguments; write re { … } [D14]/2" <<'E'
val r = re("i") { a }
E

# awk { }: dialectsh's own awk; values as variables through the environment
t awk-vars "[b, c] a\\tb \"q\"/0" <<'E'
run { printf 'a 1\nb 5\nc 9\n' > af }
println(awk([min: 3], "af") { $2 > min { print $1 } }.lines())
println(awk([v: 'a\\tb "q"']) { BEGIN { print v } })
E
t awk-input "6 2 lines/0" <<'E'
println(awk { { s += $2 } END { print s } }.input("1 2\n3 4\n"))
awk(["af"]) {
  # a } in a comment
  END { printf "%d lines\n", NR - 1 }
}
E
t awk-line "awk: syntax error at source line 3  context is    print x >>>  +* <<<  2 } awk: illegal statement at source line 3 s:1: awk: exit status 2/2" <<'E'
awk {
  BEGIN { x = 1
  print x +* 2 }
}
E
t awk-badvar "s:1: awk: variable names are words, not a b/1" <<'E'
awk(["a b": 1]) { BEGIN { } }
E

# json { }: JSON in place, values by ${ }
t json-value "[name: xé\", n: 4, dyn: [1, 2.5, -300, true, null, [:]], empty: []] 2.5 [1, [a: }]] [dyn: 1]/0" <<'E'
val n = 3
val k = "dyn"
val v = json {
  "name": "xé\"",
  "n": ${n + 1},
  ${k}: [1, 2.5, -3e2, true, null, {}],
  // a comment line
  "empty": []
}
println(v, v.dyn[1], json { [1, {"a": "}"}] }, json { ${k}: 1 })
E
t json-error "s:3:11: no ',' before ']' in JSON [J2]/2" <<'E'
val v = json {
  "a": 1,
  "b": [1,]
}
E
t json-text '{"a":[1,2.5,null],"s":"q\"\n"} true 2/0' <<'E'
val v = json { "a": [1, 2.5, null], "s": "q\"\n" }
println(v.toJson(), v.toJson().parseJson() == v, run { echo '{"k": [1,2]}' }.parseJson().k[1])
E
t json-parse-error "s:1: parseJson: line 1, column 2: a key (a string) expected/1" <<'E'
"{bad".parseJson()
E
# JSON text is UTF-8: half a surrogate pair and a stray byte are refused, so parseJson's text is text toJson writes
t json-parse-utf8 "column 2: \\uD800 is half column 6: \\uD83D is half a😀b \"a😀b\" column 4: byte 0xFF is not UTF-8,/0" <<'E'
for (t in ["\"\\uD800\"", "[1, \"\\uD83D\\u0041\"]", "\"a\\uD83D\\uDE00b\"", "\"ab" + Bytes.of(255).toText() + "\""]) {
  try { val v = t.parseJson(); println(v, v.toJson()) } catch (e) { println(e.message.substringAfter("line 1, ").substringBefore(" of a UTF-16").substringBefore(" and JSON")) }
}
E

# literals longer than Lua's register limit
"$D" --dialect lua -c 'local function rep(n, f) local t = {} for i = 0, n-1 do t[#t+1] = f(i) end return table.concat(t, ", ") end
print("val xs = [" .. rep(300, function() return "1" end) .. "]")
print("val m = [" .. rep(200, function(i) return "k"..i..": "..i end) .. "]")
print('\''val j = json { "l": ['\'' .. rep(250, function() return "2" end) .. '\''], '\'' .. rep(120, function(i) return '\''"k'\''..i..'\''": '\''..i end) .. '\'' }'\'')
print("println(xs.size, m.size, m.k199, j.l.size, j.count())")' | t long-literals "300 200 199 250 121/0"

# task and watch
# tk NAME WANT ARGS…: the build script b.dsh (written once below) with arguments
tk() {
  n=$1 w=$2; shift 2
  got=$(timeout 15 "$D" b.dsh "$@" </dev/null 2>&1; echo "/$?")
  got=$(printf %s "$got" | sed "s,[^ ]*b\.dsh:,b:,g" | tr '\n' ' ' | sed 's, */\([0-9]*\) *$,/\1,')
  if [ "$got" = "$w" ]; then echo "ok task $n"; else echo "BAD task $n: want '$w' got '$got'"; bad=1; fi; }
mkdir -p tsrc; echo x > tsrc/a.in
cat > b.dsh <<'E'
task("gen", inputs = ["tsrc/*.in"], outputs = ["t.gen"], desc = "makes t.gen") { run { touch t.gen }; println("gen") }
task("build", deps = ["gen"], inputs = ["t.gen"], outputs = ["t.out"]) {
  run { touch t.out }
  println("build")
}
task("all", deps = ["build", "gen"]) { println("all") }
task("loop1", deps = ["loop2"]) { }
task("loop2", deps = ["loop1"]) { }
E
tk list "gen  makes t.gen build all loop1 loop2/0"
tk order "gen build all/0" all
tk uptodate "gen: up to date build: up to date all/0" all
sleep 0.05; touch tsrc/a.in
tk rebuild "gen build/0" build
tk cycle "b:8: task cycle: loop1 -> loop2 -> loop1/1" loop1
tk unknown "b:8: no task nope; tasks: gen, build, all, loop1, loop2; a value for a task goes after -- (dialectsh f.dsh"\
" release -- minor) or as name=value, and the task reads it from args/1" nope
# task names before -- and without =, all checked before any runs; a missing input is an error; an aggregate task; a watch body's value
cat > b.dsh <<'E'
task("release") { println("release ${args}") }
task("build", inputs = ["src9/*.cc"], outputs = ["out9.txt"]) { run { touch out9.txt } }
task("lit", inputs = ["missing9.txt"], outputs = ["out9.txt"]) { run { touch out9.txt } }
task("default", deps = ["release"])
task("a=b") { println("ran a=b") }
E
touch out9.txt
tk args-dashdash "release [release, --, minor]/0" release -- minor
tk args-eq "release [release, bump=minor]/0" release bump=minor
tk aggregate "release []/0"
tk args-eqtask "ran a=b/0" a=b
tk args-unknown "b:5: no task minor; tasks: release, build, lit, default, a=b; a value for a task goes after -- (dialectsh"\
" f.dsh release -- minor) or as name=value, and the task reads it from args/1" release minor
tk input-glob "b:5: task build: the inputs src9/*.cc match no file/1" build
tk input-missing "b:5: task lit: the input missing9.txt does not exist; a task that makes it goes in deps = [\"…\"]/1" lit
t task-twice "s:2: task a is defined twice/1" <<'E'
task("a") { }
task("a") { }
E
printf 'int main(void){return 0;}\n' > mk.c
printf '%s\n' 'make {' '  mkapp: mk.o' '  	cc -o mkapp mk.o' '  %.o: %.c' '  	@echo compile $<' '  	@cc -c -o $@ $<' '}' \
  'task("default", deps = ["mkapp"]) { println("built " + run { ls mkapp }) }' |
  t make-block "compile mk.c cc -o mkapp mk.o built mkapp/0"
printf '%s\n' 'make {' '  mkapp: mk.o' '  	cc -o mkapp mk.o' '  %.o: %.c' '  	@cc -c -o $@ $<' '}' \
  'task("default", deps = ["mkapp"]) { println("again") }' |
  t make-block-uptodate "again/0"
t make-block-error "s:3: make: extraneous 'endif'/1" <<'E'
println("not reached")
make {
  endif
}
E
# watch: the body gets the changed files; false ends it
echo a > w1.txt
printf 'watch(["w*.txt"]) { ch -> println("changed", ch); false }\nprintln("stopped")\n' > w.dsh
(timeout 10 "$D" w.dsh </dev/null > w.out 2>&1 & sleep 0.8; echo b >> w1.txt; wait)
if [ "$(tr '\n' ' ' < w.out)" = "changed [w1.txt] stopped " ]; then echo "ok watch"; else echo "BAD watch: $(cat w.out)"; bad=1; fi
# ** in task inputs and watch, as in glob()
mkdir -p gs/d/e; echo x > gs/d/e/a.c
cat > b.dsh <<'E'
task("deep", inputs = ["gs/**/*.c"], outputs = ["deep.out"]) { run { touch deep.out }; println("deep") }
E
tk glob-deep "deep/0" deep
tk glob-deep-uptodate "deep: up to date/0" deep
sleep 0.05; touch gs/d/e/a.c
tk glob-deep-rebuild "deep/0" deep
printf 'watch(["gs/**/*.c"]) { ch -> println("changed", ch); false }\n' > w.dsh
(timeout 10 "$D" w.dsh </dev/null > w.out 2>&1 & sleep 0.8; echo b >> gs/d/e/a.c; wait)
if [ "$(tr '\n' ' ' < w.out)" = "changed [gs/d/e/a.c] " ]; then echo "ok watch-deep"; else echo "BAD watch-deep: $(cat w.out)"; bad=1; fi

t block-values "yes 9 a}b 1 true 2/0" <<'E'
if (true) run { echo yes } else run { echo no }
val _ = 9; for (x in [0]) println(x + 9)
sh { echo a}b }
awk { BEGIN { print ("#" ~ /#/) } }
println(re { (?#})a }.matches("a"))
awk { BEGIN { x = 4 / 2; print x } }
E
t sql-interp-lines "s:5: sql: no such column: nope/1" <<'E'
sql {
select ${
1
};
select nope;
}
E
t json-leading-zero "s:1:16: JSON numbers have no leading zero [J2]/2" <<'E'
println(json { 01 })
E

# jq { }: in-process jq over dsh values
t jq-filter "[b, c] 15 [2] [[a: 1, b: 5, c: 9]]/0" <<'E'
val data = json { "items": [{"name": "a", "n": 1}, {"name": "b", "n": 5}, {"name": "c", "n": 9}] }
val min = 3
println(jq(data) { .items[] | select(.n >= ${min}) | .name })
println(jq(data) { [.items[].n] | add }[0])
println(jq { {x: ${[1, 2]}, s: ${"q\"}"}} | .x | length })
println(jq(data) { .items | map({(.name): .n}) | add })
E
t jq-error "jq: error (at <stdin>:1): boom s:1: jq: exit status 5/5" <<'E'
jq([1]) { error("boom") }
E

# library blocks: import block.NAME from DSH_BLOCK_PATH (examples/blocks/block_csv.lua)
export DSH_BLOCK_PATH=$H/examples/blocks
t libblock-csv "[[name: ann, age: 31], [name: bob, age: 4]] 35/0" <<'E'
import block.csv
val text = "name,age,city\nann,31,\"Brno, CZ\"\nbob,4,Oslo\n"
val people = csv(text) { name, age: int }
println(people, people.map { it.age }.sum())
E
t libblock-needs-import "s:1:9: unknown name 'csv' [D5]/2" <<'E'
val x = csv("a") { a }
E
t libblock-missing "s:1:14: no library block 'nope' (block_nope.lua on DSH_BLOCK_PATH) [B2]/2" <<'E'
import block.nope
E
# an error the runtime half raises (DM.failat) names the script's line, not rt_csv.lua
t libblock-failat-script "s:3: csv line 2: age is not an integer: x/1" <<'E'
import block.csv
val text = "name,age\nann,x\n"
println(csv(text) { name, age: int })
E
# only absolute directories; a relative entry (it would name a file under the current directory) is an error
export DSH_BLOCK_PATH=examples/blocks; t libblock-relative "s:1:14: DSH_BLOCK_PATH: 'examples/blocks' is not an absolute"\
" directory; library blocks are read only from absolute ones [B2]/2" <<'E'
import block.csv
E
mkdir -p "$T/badblock"; echo 'return {block = = 1}' > "$T/badblock/block_broken.lua"
export DSH_BLOCK_PATH=$T/badblock
# Lua 5.4 shows at most 59 bytes of a file name, keeping the suffix after an ellipsis.
chunk=$DSH_BLOCK_PATH/block_broken.lua
if [ "$(printf %s "$chunk" | wc -c)" -gt 59 ]; then
  chunk=...$(printf %s "$chunk" | tail -c 56)
fi
t libblock-syntax "s:1:14: DSH_BLOCK_PATH: $chunk:1: unexpected symbol near '=' [B2]/2" <<'E'
import block.broken
E
unset DSH_BLOCK_PATH

export DSH_BLOCK_PATH=$H/t/dsh/blocks
t libblock-sealed "abab abab/0" <<'E'
import block.tamper
println("ab".repeat(2), run { echo abab })
E
unset DSH_BLOCK_PATH
t sql-busy-pragma "s:1: sql: not authorized/1" <<'E'
sql { pragma busy_timeout = 100000 }
E

t fences "an unbalanced { and a lone } here { make with } brace/0" <<'E'
sh {{
  cat <<'EOF'
an unbalanced { and a lone } here
EOF
}}
println(awk {{ BEGIN { print "{" } }})
make {{
  fx:
  	@echo 'make with } brace'
}}
task("default", deps = ["fx"]) { }
E
t fence-line "s:2: sh: syntax error: \"then\" unexpected/1" <<'E'
sh {{
  if then
}}
E

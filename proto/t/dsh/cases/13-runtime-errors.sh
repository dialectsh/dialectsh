# SPDX-License-Identifier: MIT

# null in a template is an error naming the hole; println(null) and toString() still show it
t r2-tmpl-null 'null null xnull - s:3: ${cfg.outDir} is null: the map has no key '"'"'outDir'"'"' (it has outdir); if'\
' nothing is meant write ${cfg.outDir ?: ""}, to show the word ${cfg.outDir.toString()}/1' <<'E'
val cfg = """{"outdir": "build"}""".parseJson()
println(null, null.toString(), "x" + null.toString(), "${cfg.outDir ?: "-"}")
val dir = "${cfg.outDir}/cache"
E
t r2-tmpl-null-name 's:2: ${x} is null, and a template does not turn null into the text null; if nothing is meant write ${x'\
' ?: ""}, to show the word ${x.toString()}/1' <<'E'
val x = null
println("a $x b")
E
t r2-tmpl-null-lit 's:1:9: null in a template: a template does not turn null into the text null; to show the word write it as text [D2]/2' <<'E'
println("a ${null}")
E
# . and .. never come from a wildcard, in glob() and in a command word
mkdir -p gd && touch gd/.cache gd/k
t r2-glob-dots "[gd/.cache] gd/.cache [gd/.cache] [gd/../gd/.cache]/0" <<'E'
println(glob("gd/.*"))
run { echo gd/.* }
println(File("gd").glob(".*"), glob("gd/../gd/.c*"))
E

# the main body's finally runs on exit() and on a signal, before onExit; the status is the exit's or 128+n
t r2-finally-exit "usage fin onExit 2/2" <<'E'
onExit { e -> println("onExit", e.status) }
try {
  if (args.size == 0) { println("usage"); exit(2) }
} catch (e) { println("caught") } finally { println("fin") }
E
t r2-finally-signal "start inner outer cmd onExit 143 SIGTERM/143" <<'E'
onExit { e -> println("onExit", e.status, e.signal) }
try {
  try { println("start"); run { /bin/sh -c 'kill -TERM $PPID; sleep 5' } } finally { println("inner") }
  println("not reached")
} catch (e) { println("caught") } finally { println("outer"); println(run { echo cmd }) }
E
# a finally that fails on the way out is told, and the exit goes on
t r2-finally-fails "finally: s:1: division by zero/4" <<'E'
try { exit(4) } finally { println(1 / 0) }
E
t r2-finally-fails2 "finally: s:1: division by zero after/4" <<'E'
try { try { exit(4) } finally { println(1 / 0) } } finally { println("after") }
E
# onExit runs before the script's jobs are dealt with: onExit { srv.kill() } ends a server; exit(n) and an error kill
# the jobs still running; the body's end waits for them
t r2-onexit-kills-job "body done onExit ran fast/0" <<'E'
val t0 = now()
val j = run { sleep 4 }.start()
onExit { j.kill(); println("onExit ran"); println(if (now() - t0 < 2) "fast" else "slow") }
println("body done")
E
t r2-exit-kills-job "fast s:3: the job 'sleep' was still running and is ended, as the script ends/1" <<'E'
val t0 = now()
onExit { println(if (now() - t0 < 2) "fast" else "slow") }
val j = run { sleep 4 }.start()
exit(1)
E
t r2-throw-kills-job "s:4: oops fast s:3: the job 'sleep' was still running and is ended, as the script ends/1" <<'E'
val t0 = now()
onExit { println(if (now() - t0 < 2) "fast" else "slow") }
val j = run { sleep 4 }.start()
throw "oops"
E
t r2-end-waits-job "body onExit 0 s:1: sh: exit status 3 note: a job's standard input is closed: if it reads one, give it .input(text)/3" <<'E'
val j = run { sh -c "sleep 0.3; exit 3" }.start()
onExit { e -> println("onExit", e.status) }
println("body")
E

# a pure value dropped as a statement is D36 when compiled; a try body,
# a call of the script's own and an effectful method stay; the line's own error (D22) comes first
t r2-dropped-trim "s:2:1: the value of .trim() is dropped: it gives a new value and changes nothing; keep it (x = x.trim(…)) or use it [D36]/2" <<'E'
var s = " a "
s.trim()
E
t r2-dropped-eq "s:2:1: the answer of '==' is dropped; to assign write =; for a check write assert(…) or if (…) [D36]/2" <<'E'
var n = 1
n == 2
E
t r2-dropped-map "s:1:1: the value of .map() is dropped: it gives a new value and changes nothing; for its effects write forEach { } [D36]/2" <<'E'
[1, 2].map { println(it) }
E
t r2-dropped-arith "s:2:1: arithmetic on its own line is dropped: its value is never used [D36]/2" <<'E'
val n = 1
n + 1
E
t r2-dropped-kept "1 bad 2/0" <<'E'
val xs = []
fun f(x) { println(x) }
f(1)
try { "x".toInt() } catch (e) { println("bad") }
xs.add(2)
println(xs[0])
E
t r2-dropped-d22 "s:1:4: a list has no method 'trim' [D22]/2" <<'E'
[].trim()
E

# SIGPIPE ignored when this script started (a container started so, `trap '' PIPE` above): commands inherit that, as
# from bash, so a write to a closed pipe is an error, not a death by SIGPIPE; the checks that want the death skip
pipeign=false
v=$(sed -n 's/^SigIgn:[[:space:]]*//p' /proc/$$/status 2>/dev/null)
v=${v#????????????}
[ -n "$v" ] && [ $(( 0x$v & 0x1000 )) -ne 0 ] && pipeign=true
if [ $pipeign = true ]; then echo "skip r2-sigpipe-own (SIGPIPE ignored on entry)"; echo "skip r2-sigpipe-file (SIGPIPE ignored on entry)"; else
# a command that meets the script's own closed stdout ends the script
# by SIGPIPE (status 141 to the shell), quietly, after finally; when stdout is not a pipe, it is reported
cat > p.dsh <<'E'
try { run { seq 1 100000 } } finally { eprintln("fin") }
println("after")
E
# the status comes from sh, not from timeout: some timeout programs (uutils, which ignores SIGPIPE) report a
# child killed by SIGPIPE as 13 instead of re-raising it
timeout 15 sh -c '"$0" p.dsh 2>pe.txt; echo $? > ps.txt' "$D" | head -c 2 > /dev/null
pw="$(cat ps.txt) $(tr '\n' ' ' < pe.txt)"
if [ "$pw" = "141 fin " ]; then echo "ok r2-sigpipe-own"; else echo "BAD r2-sigpipe-own: got '$pw'"; bad=1; fi
echo 'run { sh -c "kill -PIPE \$\$" }' > p.dsh
pw=$(timeout 15 "$D" p.dsh 2>&1 > /dev/null; echo "/$?")
pw=$(printf %s "$pw" | sed "s,[^ ]*p\.dsh:,p:,g" | tr '\n' ' ')
if [ "$pw" = "p:1: sh: killed by signal 13 /141" ]; then echo "ok r2-sigpipe-file"; else echo "BAD r2-sigpipe-file: got '$pw'"; bad=1; fi
fi

# .timeout over a block of several commands is the whole block's budget;
# .input stays E23 and says what to write
t r2-block-timeout "a s:5: sleep: timed out after 1 s, the block's budget/124" <<'E'
run {
  echo a
  sleep 0.7
  sleep 0.7
}.timeout(1)
E
t r2-block-input "s:4:2: a block of several commands has no one standard input: give .input(…) to the command that reads it,"\
" in a block of its own (run { cmd }.input(text)), or pipe it in the block (printf … | cmd) [E23]/2" <<'E'
run {
  cat
  cat
}.input("x")
E

# sleep and a command word refuse NaN and Infinity; format and toJson say NaN, not -nan
t r2-nonfinite "sleep needs seconds (a finite number 0 or more), not NaN sleep needs seconds (a finite number 0 or more),"\
" not Infinity Infinity is not a command argument: a Double that is NaN or infinite has no value to give; check it first"\
" NaN|  NaN|Infinity|-Infinity| toJson: JSON has no NaN/0" <<'E'
val n = 0.toDouble() / 0
try { sleep(n) } catch (e) { println(e.message) }
try { sleep(1.toDouble() / 0) } catch (e) { println(e.message) }
try { run { echo ${1.toDouble() / 0} } } catch (e) { println(e.message) }
println("%.2f|%5.1f|%g|%-6f|".format(n, -n, 1.toDouble() / 0, -1.toDouble() / 0))
try { println([n].toJson()) } catch (e) { println(e.message) }
E

# a bare command block as a condition is D29 naming .ok(); capitalize gets a spelling
t r2-if-run "s:1:5: a condition needs a Boolean, and run { … } gives the command's output as text: to test whether the command"\
" succeeds write run { … }.ok() [D29]/2" <<'E'
if (run { test -d / }) println("dir")
E
t r2-if-run-ok "dir/0" <<'E'
if (run { test -d / }.ok()) println("dir")
E
t r2-capitalize "s:1:14: a string has no method 'capitalize'; dialectsh script says s.take(1).uppercase() + s.drop(1) [D22]/2" <<'E'
println("ab".capitalize())
E


# distinct, distinctBy, minus, removeAll and retainAll hash by dsh's equality (numbers by value,
# lists and maps by structure), not a scan per element; the mixed-kinds refusal stays
t r1-distinct-eq "[1, 0.5, a, null, true, [1, 2], [a: 1, b: 2], 1..3, NaN, NaN, -0.0, 1/1000000000000000001, 1e-18] [3, 1,"\
" 2] [x] [1, 4] [2, 3, 2.0] s:6: 'in' compares the text \"1/2\" with the number 0.5, which differ in dialectsh script (text"\
" is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \"1/2\"/1" <<'E'
val nan = 0.0.toDouble() / 0.0.toDouble()
val wide = 1 / 1000000000000000001
println([1, 1.toDouble(), 0.5.toDouble(), 1/2, "a", "a", null, null, true, true, [1, 2], [1.toDouble(), 2], ["a": 1, "b": 2], ["b": 2, "a": 1.toDouble()], 1..3, 1..3, nan, nan, -0.0.toDouble(), 0, wide, wide, wide.toDouble()].distinct())
println([3, 1, 2, 3, 1].asSequence().distinct().toList(), ["x", "y", "x"].distinctBy { it.length })
val l = [1, 2, 3, 4, 2.toDouble()]; l.removeAll([2, 3]); val l2 = [1, 2, 3, 4, 2.toDouble()]; l2.retainAll([2, 3]); println(l, l2)
println([0.5.toDouble()].minus(["1/2"]))
E
t r1-distinct-fast "20000 10000 20000 true/0" <<'E'
val t0 = now()
val xs = (1..20000).toList()
println(xs.distinct().size, xs.minus((1..10000).toList()).size, xs.map { [it, "k${it}"] }.distinctBy { it[1] }.size, (now() - t0).toDouble() < 2.0)
E


# a selector's null is no key, for a list and a Sequence alike; false is compared, not taken for "none"
t r6-maxby-null "1 s:2: maxBy { }: the selector gave null, and a key is a number, a string or a list of them; give a key for"\
" every element (it.x ?: 0), or filter first/1" <<'E'
println([1, 2, 3].asSequence().maxBy { -it })
println([1, 2, 3].asSequence().maxBy { if (it == 1) null else it })
E
t r6-minby-null "s:1: minBy { }: the selector gave null, and a key is a number, a string or a list of them; give a key for"\
" every element (it.x ?: 0), or filter first/1" <<'E'
println([1, 2, 3].minBy { if (it == 2) null else it })
E
t r6-maxby-false "s:1: '<' compares two numbers or two strings, not a Boolean and a Boolean/1" <<'E'
println([1, 2, 3].asSequence().maxBy { it != 1 })
E


# -2^62 is an Int, so its ceiling and its roundToInt() are itself
t r7-r13-minint "-4611686018427387904 -2 -4611686018427387903 -4611686018427387904 -4611686018427387903 -4611686018427387904/0" <<'E'
val lo = -4611686018427387904
println(math.ceil(lo), math.ceil(-5/2), math.ceil(-4611686018427387903 - 1/2), lo.roundToInt(), (-4611686018427387903 - 1/2).roundToInt(), (-4611686018427387903 - 1/2).roundToInt("floor"))
E

# a regex branch of when (s) matches the whole subject; it used to never match
t when-regex "err:boom whole none null s:7: a when branch is a regex, which matches text, but the subject is an integer; write when (x.toString())/1" <<'E'
fun kind(s) = when (s) { re { ^ERR: (.*) } -> "err:" + re { ^ERR: (.*) }.find(s)!!.groups[1]; "x" -> "x"; else -> "none" }
println(kind("ERR: boom").replace(" ", ""))
val r = re { a+b }
println(when ("aab") { r -> "whole"; else -> "part" }, when ("xaab") { r -> "whole"; else -> "none" })
val n: String? = null
println(when (n) { r -> "m"; else -> "null" })
println(when (5) { re { 5 } -> "five"; else -> "no" })
E
# replaceFirst (Kotlin's), text and regex, as replace
t replace-first "baa xyz a#b2c3 1ab2c3 f0o hEllo héllo xa/0" <<'E'
println("aaa".replaceFirst("a", "b"), "xyz".replaceFirst("a", "b"))
println("a1b2c3".replaceFirst(re { \d }, "#"))
println("a1b2c3".replaceFirst(re { (\w)(\d) }) { it.groups[2] + it.groups[1] })
println(re { o }.replaceFirst("foo", "0"))
println("héllo héllo".replaceFirst(re { é }) { "E" })
println("a".replaceFirst("", "x"))
E

# SPDX-License-Identifier: MIT

# call traces (spec/10 "Call traces"): the error line as before, then the script's functions, innermost first
tt trace-calls "s:2: null has no 'bar'; use ?.bar   at inner s:2)   at middle s:4)   at outer s:6)   at s:7/1" <<'E'
fun inner(m) {
  return m.bar
}
fun middle(x) = inner(x)
fun outer() {
  middle(null) }
outer()
E
# a lambda, a when as a value (a function of the compiler's own: its line is kept) and a try with finally that lets the error through
tt trace-lambda-finally "cleanup s:3: null has no 'foo'; use ?.foo   at pick s:3)   at lambda s:6)   at helper s:6)   at guarded s:8)   at s:9/1" <<'E'
fun pick(x) = when (x) {
  1 -> "one"
  else -> x.foo
}
fun helper(xs) {
  xs.forEach { println(pick(it)) } }
fun guarded(xs) {
  try { helper(xs) } finally { println("cleanup") } }
guarded([null])
E
# a command that fails in a shared helper: which call it was
tt trace-command "s:2: false: exit status 1   at deploy s:2)   at s:4/1" <<'E'
fun deploy(ok) {
  if (ok) run { true } else run { false } }
deploy(true)
deploy(false)
E
# recursion: the same line is counted; an error at the top level, or in a catch body, has no trace
tt trace-recursion "1 s:2: bottom   at f s:2)   (3 more of the line above)   at s:4/1" <<'E'
fun f(n) {
  if (n == 0) throw "bottom"; f(n - 1) }
println("x".length)
f(3)
E
tt trace-top-only "s:2: null has no 'x'; use ?.x/1" <<'E'
val m = null
println(m.x)
E
# an error out of db.use { } and db.transaction { }: the blocks keep the trace (they roll back and close first)
tt trace-db "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:4)   at work s:3)   at lambda s:8)   at s:8/1" <<'E'
fun bad(x) { return x.foo }
fun work(db) {
  db.transaction {
    bad(null)
  }
}
val db = sqlite.open(":memory:")
db.use { work(it) }
E
# DSH_NOTRACE leaves the trace out
t trace-off "s:1: boom/1" <<'E'
fun f() { throw "boom" }
f()
E
tt trace-catch-body "a s:3: boom/1" <<'E'
try { throw "a" } catch (v) {
  println(v)
  throw "boom" }
E
# the runtime blocks that run the script's code, clean up and raise its error again keep its trace (a task's body, which
# runs at the script's end, has no top-level line); and across await: the task's frames, then where it was awaited
tt trace-task "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at work s:2)   at lambda s:4)/1" build <<'E'
fun bad(x) { return x.foo }
fun work() { bad(null) }
task("lib") {
  work()
}
task("build", deps = ["lib"]) { println("not here") }
E
tt trace-writer "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:3)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
File("w.txt").useWriter { w ->
  bad(null)
}
E
tt trace-tempdir "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
File.withTempDir { d -> bad(null) }
E
tt trace-sequence "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   at s:2/1" <<'E'
fun bad(x) { return x.foo }
println([1, 2].asSequence().map { bad(null) }.toList())
E
tt trace-await "1 s:1: deep   at inner s:1)   at lambda s:3)   in the task started at s:3, awaited at:   at mid s:4)   at"\
" lambda s:7)   in the task started at s:6, awaited at:   at s:10/1" <<'E'
fun inner() { throw "deep" }
fun mid() {
  val c = async { inner() }
  c.await()
}
val b = async {
  mid()
}
println(async { 1 }.await())
b.await()
E
tt trace-unawaited "end s:1: lost   at bad s:1)   at lambda s:3)   in the task started at s:2, never awaited/1" <<'E'
fun bad() { throw "lost" }
async {
  bad()
}
println("end")
E
tt trace-async-blocks "4 s:1: null has no 'foo'; use ?.foo (in the task started on line 3)   at bad s:1)   at lambda s:3)  "\
" in the task started at s:3, awaited at:   at s:3/1" <<'E'
fun bad(x) { return x.foo }
println(withTimeout(5) { scope { 1 } } + [1].mapAsync { it }.size + awaitAll(async { 2 })[0])
scope { async { bad(null) } }
E
tt trace-timeout "s:1: null has no 'foo'; use ?.foo   at bad s:1)   at lambda s:2)   in the task started at s:2, awaited at:   at s:2/1" <<'E'
fun bad(x) { return x.foo }
withTimeout(5) { bad(null) }
E
# a caught failure of a task leaves no trace behind for a later error
tt trace-caught-task "caught s:5: null has no 'y'; use ?.y/1" <<'E'
fun bad() { throw "x" }
val t = async { bad() }
try { t.await() } catch (e) { println("caught") }
val m = null
println(m.y)
E
# a try that lets the error through in a task, or a runtime block there, keeps the
# task's frames and the awaiting ones (for a thrown value too); a test's or task's body keeps its trace at every level;
# a caught withTimeout leaves no task behind; a finally's own error is traced where it is raised; a long first parameter
# name; two functions on one line, and a try body on the line of a function
tt trace-task-finally "s:1: boom   at bad s:1)   at inTask s:2)   at lambda s:3)   in the task started at s:3, awaited at:   at caller s:3)   at s:4/1" <<'E'
fun bad() { throw "boom" }
fun inTask() { try { bad() } finally { } }
fun caller() { async { inTask() }.await() }
caller()
E
tt trace-task-finally-chain "s:1: null has no 'foo'; use ?.foo (in the task started on line 3)   at bad s:1)   at lambda"\
" s:3)   in the task started at s:3, awaited at:   at mid s:4)   at lambda s:7)   in the task started at s:6, awaited at:   at top s:9)   at s:10/1" <<'E'
fun bad(x) { return x.foo }
fun mid() {
  val c = async { bad(null) }
  try { c.await() } finally { }
}
val b = async {
  mid()
}
fun top() { try { b.await() } finally { } }
top()
E
tt trace-test-body "s:1: fail   at bad s:1)   at lambda s:2)/1" test:foo <<'E'
fun bad() { throw "fail" }
test("foo") { bad() }
E
tt trace-task-throw "s:1: fail   at bad s:1)   at lambda s:2)/1" <<'E'
fun bad() { throw "fail" }
task("default") { bad() }
E
tt trace-timeout-caught "caught s:1: null has no 'foo'; use ?.foo   at bad s:1)   at later s:2)   at s:4/1" <<'E'
fun bad(x) { return x.foo }
fun later() { bad(null) }
try { withTimeout(5) { bad(null) } } catch (e) { println("caught") }
later()
E
tt trace-finally-own "s:1: null has no 'foo'; use ?.foo   at boom s:1)   at fromFin s:3)   at s:4/1" <<'E'
fun boom(x) { return x.foo }
fun fromTry() { boom(null) }
fun fromFin() { boom(null) }
try { fromTry() } finally { fromFin() }
E
tt trace-long-param "s:2: boom   at deepFunc s:2)   at caller s:4)   at s:6/1" <<'E'
fun deepFunc(this_is_a_very_long_parameter_name_exceeding_31_bytes) {
  throw "boom" }
fun caller() {
  deepFunc(1)
}
caller()
E
tt trace-one-line "s:1: boom   at f s:1)   at g s:1)   at s:1/1" <<'E'
fun f() { throw "boom" }; fun g() { f() }; g()
E
tt trace-try-on-fun-line "s:1: boom   at bad s:1)   at lambda s:2)   at f s:2)   at s:3/1" <<'E'
fun bad() { throw "boom" }
fun f() { [1].forEach { d -> try { bad() } finally { } } }
f()
E
# a lambda's key is its own as a named function's is: not a function's with the same
# parameter on its line, not another lambda's, not a try body's; a catch body's is never a function's
tt trace-lambda-fun-line "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   at s:1/1" <<'E'
fun a(x) { return x }; val g = { x -> x.foo }; g(null)
E
tt trace-fun-lambda-line "s:1: null has no 'foo'; use ?.foo   at a s:1)   at s:1/1" <<'E'
val g = { x -> x }; fun a(x) { return x.foo }; a(null)
E
tt trace-two-lambdas "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   (1 more of the line above)   at s:1/1" <<'E'
val f = { x -> x.foo }; val g = { x -> f(x) }; g(null)
E
tt trace-two-it-lambdas "s:1: null has no 'foo'; use ?.foo   at lambda s:1)   (1 more of the line above)   at s:1/1" <<'E'
val f = { it.foo }; val g = { f(it) }; g(null)
E
tt trace-lambda-try-line "s:1: null has no 'foo'; use ?.foo/1" <<'E'
val f = { -> 1 }; try { val x = null; println(x.foo) } finally { }
E
tt trace-catch-fun-line "s:1: null has no 'foo'; use ?.foo/1" <<'E'
fun f(e) { return e }; try { throw "x" } catch (e) { val m = null; println(m.foo) }
E
# in a task, a finally's own error with the text of the try's is traced where the finally
# raised it; one that ends well leaves the try's trace
tt trace-task-finally-own "s:1: null where a value is needed (!!) (in the task started on line 4)   at bad s:1)   at fromFin"\
" s:3)   at lambda s:4)   in the task started at s:4, awaited at:   at s:5/1" <<'E'
fun bad() { val x: String? = null; return x!!.length }
fun fromTry() { bad() }
fun fromFin() { bad() }
val t = async { try { fromTry() } finally { fromFin() } }
t.await()
E
tt trace-task-finally-well "s:1: null where a value is needed (!!) (in the task started on line 4)   at bad s:1)   at"\
" fromTry s:2)   at lambda s:4)   in the task started at s:4, awaited at:   at s:5/1" <<'E'
fun bad() { val x: String? = null; return x!!.length }
fun fromTry() { bad() }
fun fromFin() { try { bad() } catch (e) { } }
val t = async { try { fromTry() } finally { fromFin() } }
t.await()
E
# a task's failure that ends the task that started it (never awaited there) says so, then
# the trace goes on with that task
tt trace-kid-unawaited "s:1: null has no 'foo'; use ?.foo (in the task started on line 2)   at bad s:1)   at lambda s:4)  "\
" in the task started at s:3, never awaited   in the task started at s:2, awaited at:   at s:8/1" <<'E'
fun bad(x) { return x.foo }
val t = async {
  async {
    bad(null)
  }
  1
}
t.await()
E

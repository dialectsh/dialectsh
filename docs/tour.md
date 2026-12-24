# A tour of dialectsh script

For Python, use the [experimental Python frontend guide](frontends/python.md). Python is a separate
Python 3.13 subset compiled to Lua; the examples below use dialectsh script.

dialectsh script is a shell script language with Kotlin's syntax and Groovy's map literals. It is meant for the
scripts people write in bash today: glue around commands, files, JSON, a small database, a build. It keeps what
makes sh good at that work (commands, pipes and redirections are written as in sh) and replaces what makes sh
scripts fragile: word splitting, quoting, unset variables, and failures that pass unseen. It compiles to Lua and
runs on the same runtime as dialectsh's other languages.

**The language is experimental.** 0.2 will change it without a migration path. Its limits in 0.1 are listed
[near the end](#what-01-does-not-have).

Every example on this page was run with the 0.1 build, and the output shown is what it printed. To follow along,
build dialectsh and put its `build` directory on `PATH` (see the [README](../README.md)). Save an example as
`file.dsh` and run it with `dialectsh file.dsh`, or run one line with `dialectsh -c '…'`.

Started at a terminal with no script, `dialectsh` is an interactive prompt. The prompt is **command-first**: a line
runs as a command, as in sh (`ls -l`, `git status | head`). `val` and `var` lines are dialectsh script. Any other
line of dialectsh script starts with `:`, and a line that starts with `=` prints the value of an expression:

```text
~ ▷ val x = [1, 2, 3]
~ ▷ : println(x.map { it * 2 })
[2, 4, 6]
~ ▷ = 7 / 2
3.5
~ ▷ exit
```

At the prompt, `cd "my dir"`, `cd 'my dir'` and `cd my\ dir` change directory. In `cd app/blog/[slug]`,
`cd {{cookiecutter.project_slug}}` and `cd routes/{*path}`, brackets, braces and wildcards are literal.
`cd ~` goes home and `cd ~archive` enters a directory named `~archive`.
In scripts, give the command block `.cwd(dir)` instead.

## A first script

```kotlin
val dir = File.createTempDir()
for (n in ["main.c", "util.c", "notes.txt"]) (dir / n).writeText("hello\n")

val names = run { ls $dir }.lines()                  // a command's output, as a list of lines
for ((ext, group) in names.groupBy { it.substringAfterLast(".") }) {
  println("$ext: ${group.joinToString(" ")}")
}
val bytes = run { cat $dir/main.c $dir/util.c | wc -c }.toInt()
println("C sources: $bytes bytes")
dir.deleteRecursively()
```

```text
c: main.c util.c
txt: notes.txt
C sources: 12 bytes
```

The language around the commands is Kotlin's: `val`, lambdas, string templates, collection methods. The commands
are sh's: `run { … }` holds words, pipes and redirections, and `$dir` inside it is a value passed as one argument.
The rest of this page takes these parts one at a time.

Two rules come back again and again:

- **Commands live only in blocks.** `run { ls -l }`, `sh { … }` and `sql { … }` run commands or queries; everything
  else is the language. A bare word is never a command.
- **Values are bound, never pasted.** `$name` in a command or a query is one argument or one SQL parameter, whatever
  text it holds (a list gives one argument per element). There is no quoting to get wrong. The shell never reads a
  value as code; only a command told to run text, such as `sh -c`, does.

And one principle: **dialectsh script may refuse, but it does not guess quietly.** Where another language would give
a surprising value, it stops with an error that says what to write instead. The last section lists some.

## Values

```kotlin
val langs = ["kotlin", "groovy", "lua"]            // a list, 0-based
val born = [kotlin: 2011, groovy: 2003, lua: 1993]  // a map, Groovy style
println(langs[0], langs.size, born.lua, born["kotlin"])
println(langs.filter { born[it] > 2000 }.map { it.uppercase() })
for ((name, year) in born) println("$name is ${2026 - year} years old")
println((1..10 step 3).toList(), (5 downTo 1).toList())
```

```text
kotlin 3 1993 2011
[KOTLIN, GROOVY]
kotlin is 15 years old
groovy is 23 years old
lua is 33 years old
[1, 4, 7, 10] [5, 4, 3, 2, 1]
```

`val` names a value, `var` a variable you can assign again. `println` takes any number of values and separates them
with a space. Lists and maps can always be changed; maps keep their insertion order.

### Numbers are exact

```kotlin
println(7 / 2, 0.1 + 0.2 == 0.3, 1 / 2 + 1 / 4)
println(7 div 2, (-7).floorDiv(2), 7 % 3)
val share = 1 / 3
println(share.toString(), share.decimal(2), "%.1f".format(share), share.toDouble())
println((7 / 2).roundToInt(), "2.50".toRational() * 2, 2.5 is Rational, 2 is Int)
println(1 / 3)
```

```text
3.5 true 0.75
3 -4 1
1/3 0.33 0.3 0.3333333333333333
4 5 true true
numbers.dsh:6: 1/3 is a fraction with no decimal form, so it is not put into text quietly ('/' is exact): for integer division write a div b, for a decimal x.decimal(2) or "%.2f".format(x), for the fraction itself x.toString()
```

Integers and fractions are exact: `7 / 2` is `3.5`, and `0.1 + 0.2 == 0.3` holds. Integer division is the word
`div` (toward zero, as Kotlin's `Int / Int` and sh's `$(( ))`); `floorDiv` rounds down. A Double comes only when you
ask for one (`toDouble()`, the `math` functions) or when a JSON, YAML or TOML number has no exact value that fits (`1e300`). A result too large to keep exactly is an error, never a wrap or a
rounding. The last line shows the principle at work: printing `1/3` into a report is almost never what was meant, so
it stops and names the ways to say what you want.

A fraction is refused where an integer must be: an index, a count, a range end, a command argument. So a forgotten
`div` stops the script instead of passing on some inputs and failing on others.

Integers have 64 bits: the largest is 9223372036854775807, the least −9223372036854775808. There is one integer type, `Int`. A result outside the range is an error, not a wrapped value as in Kotlin and not a silent Double:

```kotlin
val max = 9223372036854775807
println(max, max is Int)
println(max + 1)
```

```text
9223372036854775807 true
big.dsh:3: integer overflow: the result of '+' does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()
```

### Text is not a number

A command's output, a CSV cell and a value read from a file are text, even when they look like a number. dialectsh
script never reads them as numbers on its own, and where an operator would quietly do the wrong thing with such text
it stops instead:

```kotlin
val count = "10"
println(count.toInt() + 5, count + 5.toString(), "0x10" + 1)
println(count + 5)
```

```text
15 105 0x101
text.dsh:3: '+' joins the text "10" with 5, giving "105"; for the sum, if it fits, write s.toInt() + n; to join write "$s$n" or s + n.toString()
```

The rule, for text that reads as a number (digits, a decimal, an exponent or a fraction, such as `10`, `-0.5`, `1e3`
or `2/3`):

- `text + number` is an error that names the sum (`s.toInt() + n`, `s.toRational() + n`, or `s.toDouble() + n`
  where the value is too large or small to keep exactly, except for a fraction: below) and the join
  (`s + n.toString()`). A string literal is no
  exception: `"10" + 5` is the same error. Text that does not read as a number joins as usual: `"0x10" + 1` is
  `0x101`, `"v" + 2` is `v2`.
- `==`, `!=` and a `when (s)` branch such as `0 ->` refuse text against a number, whatever the two values are
  (`"1001" == 0` too), so a comparison that would be false on every run does not pass unnoticed. Text that does not
  read as a number is simply unequal (`"abc" == 0` is false). `in` refuses only text that reads as the number it
  meets (`"1" in [1, 2]`).
- The rule holds for text whose number is too large or too small to keep exactly: `"1e20" + 1`,
  `"9223372036854775808" + 1` and `"1e-400" == 0` are errors too, and the message suggests `s.toDouble()`, the
  approximate value. A fraction that large or small, such as `"99999999999999999999/7"`, is refused the same way,
  but no conversion reads it, so the message names only the join (`+`) or the text (`==`).

Convert once, where the text comes in: `val n = run { wc -l < f }.toInt()`.

## Strings

```kotlin
val name = "héllo"
println(name.length, name.uppercase(), name.byteLength)
println("${name.length} chars in '$name'")
println("a,b,,c".split(","), "  pad  ".trim(), "x".repeat(3))
println("v1.2.3".removePrefix("v").split(".").map { it.toInt() })
val text = """
    first line
    second line
"""
println(text.lines())
println("%-6s|%5.2f|%d".format("id", 3.14159, 42))
println("Crème brûlée, 5 €".toAscii(), "naïve 日本!".toAscii(""))
```

```text
5 HÉLLO 6
5 chars in 'héllo'
[a, b, , c] pad xxx
[1, 2, 3]
[first line, second line]
id    | 3.14|42
Creme brulee, 5 EUR naive !
```

Strings count characters, not bytes. Every double-quoted string is a template: `$name` and `${expr}`. Triple quotes
remove the common indentation and, as Kotlin's `trimIndent()`, the line break after the opening `"""` and the one before
the closing `"""`, so the text has no final line end: add `"\n"` where a file or a command wants one. `split` and `replace` take plain text, as in Kotlin; a regex comes from a `re { }`
block (below). `toInt()` is strict: `" 42 "` and `"3.0"` are errors, not quiet guesses.
`toAscii()` transliterates with the table of iconv `//TRANSLIT`, the same in every locale; what has no ASCII form
becomes `?`, or the text you give (`""` drops it).

## Collections

```kotlin
val xs = [5, 3, 8, 1]
xs.add(4)
println(xs.sorted(), xs.max(), xs.sum(), xs.average())
println(xs.filter { it > 3 }.map { it * 10 }, xs.any { it > 7 }, xs.count { it % 2 == 0 })
println(xs.sortedDescending().take(2), xs.indexOf(8), 8 in xs)
val words = ["apple", "avocado", "banana", "blueberry", "cherry"]
println(words.groupBy { it[0] })
println(words.associate { [it, it.length] })
val m = [a: 1, b: 2]
m["c"] = 3
m.remove("a")
println(m, m.keys, m.values, m.getOrDefault("z", 0))
println(m.filter { it.value > 2 }, m.map { k, v -> "$k=$v" })
```

```text
[1, 3, 4, 5, 8] 8 21 4.2
[50, 80, 40] true 2
[8, 5] 2 true
[a: [apple, avocado], b: [banana, blueberry], c: [cherry]]
[apple: 5, avocado: 7, banana: 6, blueberry: 9, cherry: 6]
[b: 2, c: 3] [b, c] [2, 3] 0
[c: 3] [b=2, c=3]
```

Many of Kotlin's collection methods are there under their Kotlin names; for one that is missing, the error names
the dialectsh way. A lambda with one parameter calls it `it`; a map
lambda gets an entry (`it.key`, `it.value`) or two parameters (`k, v ->`). There are no sets and no pairs:
`distinct()` and map keys stand in for sets, and a two-element list for a pair.

During `for` or `forEach` you can replace an existing value. Adding or removing entries raises an error on the
next iteration check, even if the size is back to its original value. To rename keys, loop over a copy with
`for (k in m.keys)`.

## Functions

```kotlin
fun greet(name, greeting = "hello") = "$greeting, $name"
println(greet("ada"), greet(greeting = "hi", name = "bob"))

fun fib(n) {
  if (n < 2) return n
  return fib(n - 1) + fib(n - 2)
}
println((0..10).map { fib(it) })

val twice = { x -> x * 2 }
fun applyAll(xs, f) = xs.map(f)
println(applyAll([1, 2, 3], twice))

fun area(w: Int, h: Int): Int = w * h
println(area(3, 4))
```

```text
hello, ada hi, bob
[0, 1, 1, 2, 3, 5, 8, 13, 21, 34, 55]
[2, 4, 6]
12
```

You can pass arguments by name. A default applies only when you leave the argument out, as in Kotlin: leave out
trailing arguments, or name a later one (`greet(greeting = "hi", name = "bob")`). An explicit `null` is passed
as null, so a function that wants a fallback for null writes `greeting ?: "hello"` itself. Calls of a declared `fun` are checked before the script runs. A missing required
argument or an unknown name is an error at load time. Type annotations are optional and checked: a value of
the wrong type is an error when it is bound, passed or returned. A function type such as `(Int) -> Int` checks
the argument and result at each call. The checks still apply when you replace a function in a data class by
assignment or `copy`. Binding a typed list or map checks its current contents and stores any checked functions
in that same collection. Rebinding the collection reuses each distinct function type check.

## Data classes and `when`

```kotlin
data class Point(val x, val y, var label = "")
val p = Point(1, 2)
p.label = "start"
println(p, p == Point(1, 2, "start"), p.copy(y = 5))
val (x, y) = p
println(x + y)

fun describe(v) = when (v) {
  is Int -> "an int"
  is String -> "a string of ${v.length}"
  is Point -> "a point at ${v.x}"
  else -> "something else"
}
println([1, "abc", p, [1]].map { describe(it) })

fun grade(score) = when {
  score >= 90 -> "A"
  score >= 75 -> "B"
  else -> "C"
}
println([95, 80, 60].map { grade(it) })
println(when ("ERR: disk full") { re { ERR: (.*) } -> "error"; else -> "ok" })
```

```text
Point(x=1, y=2, label=start) true Point(x=1, y=5, label=start)
3
[an int, a string of 3, a point at 1, something else]
[A, B, C]
error
```

Data classes are the only kind of class. They compare by value, print their fields, and have `copy`. A `val` field
cannot be set (the error names `copy`), and an unknown field is an error, not `null`. A regex branch of `when`
matches the whole subject, as sh's `case` does.

## Errors

```kotlin
fun parse(s) {
  try { return s.toInt() } catch (e) { println("not a number: " + e.message) }
  return 0
}
println(parse("42"), parse("x"))

val v = try { "12".toInt() * 2 } catch (e) { -1 }
println(v)

try {
  run { false }
} catch (e: CommandFailure) {
  println("failed: status ${e.status}, line ${e.line}")
}

try { throw "boom" } catch (e) { println("caught $e") } finally { println("cleanup") }
```

```text
not a number: 'x' is not an integer
42 0
24
failed: status 1, line 11
caught boom
cleanup
```

A failed command raises, as `set -e` would make it in sh. An error the runtime raises is a record with `message`,
`file`, `line` and `kind`. `catch (e: T)` takes one kind. `try` is also a value. `exit(n)` and signals skip
`catch`. `finally` runs on `exit(n)`, and when SIGHUP, SIGINT (Ctrl-C) or SIGTERM ends the script.

`onExit { e -> … }` runs once at script end, after `finally`. On exit or a signal these blocks share
five seconds for cleanup. A second signal skips the rest. `kill -9` or a crash skips cleanup.

## Commands

```kotlin
val name = "a file; rm -rf ~"
val dir = File.createTempDir()
run { touch $dir/$name }                     // one argument, never re-parsed
println(run { ls $dir }.lines())
val n = run { ls $dir | wc -l }.toInt()       // a value position captures the output
println(n)
val extra = null
run { echo start ${extra?} end }              // ${x?}: maybe nothing
for (line in run { printf 'a\nb\n' }) println("got $line")
println(run { grep -q zzz /etc/hostname }.ok())
val r = run { ls /nonexistent }.result()
println(r.status, r.stderr.isNotEmpty())
dir.deleteRecursively()
```

```text
[a file; rm -rf ~]
1
start end
got a
got b
false
2 true
```

`run { }` standing alone runs the command and shows its output; a status other than 0 raises. Where a value is
needed, it captures the output without the trailing newline. Inside the block are words, quotes, pipes and
redirections. There is no word splitting and no globbing of values, and no `&&`: write two statements. A null or an
empty list as an argument is refused (`rm $files` with no files is the mistake this catches); `${x?}` says "maybe
nothing". A value starting with `-` is refused where the command would take it as an option; put `--` first (`printf -- '%s\n' $x`) or write `${x!}`.

The same rule holds at the end of a lambda: `run { }` alone on its last line runs the command, and the lambda gives
null. Where the lambda's value is used, write the verb: `files.map { run { wc -l $it }.text() }`. Without it,
`map`, `filter` and the like refuse the lambda before the script runs (D29), or, for a lambda kept in a `val`, before
its first call. Parentheses change nothing: `(run { … })` as a statement or at the end of a lambda is refused, since it
would neither show the output nor give it.

A command pattern ending in `/` matches only directories and keeps the slash. For example, `run { echo */build/ }`
prints `api/build/` and skips a regular file named `tools/build`. If nothing matches, the command fails before it runs.

| After `run { … }` | Gives |
| --- | --- |
| `.text()`, `.lines()`, `.toInt()` | the output |
| `.ok()` | `true` for status 0 and `false` for other exit statuses, with the exceptions below |
| `.status()` | the exit status of the rightmost failed stage, or the last stage if none failed. An upstream SIGPIPE is ignored when the next stage succeeds. Other signals raise an error. |
| `.result()` | `stdout`, `stderr`, `status`, `signal`, `stages` without raising for a failed status. Use `.result().stages.map { it.status }` to see each stage's status. |
| `.allow([grep: 1])` | accept that status from that command |
| `.start()`, `.capture().start()` | a background job: `wait()`, `kill()`, `isDone()`, and its output later |
| `.cwd(d)`, `.env(m)`, `.input(text)`, `.timeout(s)` | settings, before the verb |

By default, for `grep`, `egrep`, `fgrep`, `zgrep`, `test`, `[`, `diff` and `cmp`, `.ok()` returns `false` for status 1 and
raises `CommandFailure` for a status above 1. For example, `grep` returns 1 for no match and 2 for an invalid
pattern. Use `.status() == 0` to get a Boolean for every normal exit. Both methods handle signals the same way.

The utilities inside `run { }` are dialectsh's own POSIX versions (from toybox), but `PATH` order decides: another
program of that name that comes first on `PATH` runs instead ([command lookup](architecture.md#command-lookup)),
and a full path always names that file. They are close to GNU's but differ in places. For example, `ls -lh` rounds sizes down where GNU rounds up, `ps aux` is refused
(write `ps -ef`) and bundled `sort` compares text in byte order, as bundled `join` expects. In a UTF-8 locale, `sort -t│ -k2,2n`
uses the whole `│` character to separate fields. In the C locale, `ls -l` shows an old date as `Sep  9  2001`.
Use `ls -l --time-style=iso` to show it as `2001-09-09`. A script's arguments are `args` (`args[0]` is the first
one after the script name), and `env.NAME` is the environment.

Bundled `seq` uses integer steps for decimal operands that fit in signed 64-bit units at a common scale
of 0 to 18 decimal places. The first value and step set the printed precision. For example, `seq 0 0.1 0.3`
prints `0.0`, `0.1`, `0.2`, `0.3`. With `-w`, leading zeroes on either endpoint count toward the width.
Wider numbers use floating point and can lose the last value. An explicit `-f` format uses long double
arithmetic. For example, `seq -s, -f %.1f 0.1 0.05 0.2` prints `0.1,0.2,0.2`.
A NaN operand stops `seq` with status 1 and no output.

### Files

```kotlin
val tmp = File.createTempDir()
try {
  val f = tmp / "notes.txt"
  f.writeText("one\ntwo\n")
  println(f.readLines(), f.size(), f.exists())
  (tmp / "cfg.json").writeText([port: 8080, debug: true].toJson())
  println((tmp / "cfg.json").readText().parseJson().port)
  println(tmp.listFiles().map { it.name }.sorted())
  run { wc -l < $f }
} finally {
  tmp.deleteRecursively()
}
```

```text
[one, two] 8 true
8080
[cfg.json, notes.txt]
2
```

`File(path)` reads and writes text, lines, JSON and bytes, lists and walks directories, and is one argument in a
command. `/` joins paths. A write that replaces a file is atomic by default (a rename); appends write in place. `glob("*.c")` lists files by pattern.

## Blocks: other languages inside a script

```kotlin
sql { create table t(name text, year int) }
for ((k, v) in [kotlin: 2011, lua: 1993]) sql { insert into t values ($k, $v) }
println(sql { select name from t where year > ${2000} })

println(re { (\d+)-(\d+) }.find("call 12-34")?.groups)
println("a=1 b=2".replace(re { (\w)=(\d) }) { it.groups[2] + it.groups[1] })

val cfg = json { {"name": "demo", "ports": [80, 443]} }
println(cfg.name, cfg.ports, jq(cfg) { .ports | add })

println(sh("it's") { printf '%s\n' "$1" | tr a-z A-Z })
println(awk { BEGIN { print 6 * 7 } })
```

```text
[[name: kotlin]]
[12-34, 12, 34]
1a 2b
demo [80, 443] [523]
IT'S
42
```

Each block is its own language, with its own lexer, and script values enter only as bound values:

| Block | Language | Values arrive as |
| --- | --- | --- |
| `run { }` | commands, pipes, redirections | one argument each (a list: one per element) |
| `sh { }`, `sh(a, b) { }` | POSIX sh (runs with `set -e -o pipefail`) | `$1`, `$2`, … |
| `sql { }`, `sql(db) { }` | SQLite (an in-memory database by default; `sqlite.open(path)` for a file) | SQL parameters |
| `re { }` | PCRE2 regular expressions | escaped literal text |
| `json { }` | JSON literals | values |
| `jq(x) { }` | jq filters | the input |
| `awk { }` | awk programs | awk variables |
| `make { }` | Makefile rules, added to the script's tasks | |

An `sh`, `awk` or `make` block whose text is full of braces takes a fence: `sh {{ … }}`. A syntax error in a `run` or
`sh` block stops the script before its first line runs; `sql`, `jq` and `awk` blocks are checked by their engines
when they run. In a regex `\d`, `\w` and `\s` are Unicode; write `[0-9]` for ASCII
digits.

## Tables

```kotlin
val t = Table.fromCsv("name,size\na.c,5\nbig.bin,200000\nb.c,70\n", types = [size: "int"])
println(t)
t.filter { it.size > 10 }.orderByDescending("size").print()
for (r in t.orderBy("name")) println(r.name, r.size)
val total = sql(files = t) { select sum(size) as bytes from files }
total.print()
```

```text
Table(3 rows: name, size)
╭───┬─────────┬────────╮
│ # │  name   │  size  │
├───┼─────────┼────────┤
│ 0 │ big.bin │ 200000 │
│ 1 │ b.c     │     70 │
╰───┴─────────┴────────╯
a.c 5
b.c 70
big.bin 200000
╭───┬────────╮
│ # │ bytes  │
├───┼────────┤
│ 0 │ 200075 │
╰───┴────────╯
```

A `Table` has named, typed columns and can be read any number of times. Sources include CSV, TSV and JSON-lines
text (`Table.fromCsv`, `Table.fromTsv`, `Table.fromJsonLines`), CSV files (`File(p).readCsvTable()`), SQLite queries
(`sql { … }.toTable()`). A `TableStream` is the lazy, read-once form: `Table.ls(dir)`, `Table.walk(dir)` and
`Table.ps()` give one, as does `File("big.csv").csvStream()`, which reads in constant memory; `.toTable()` makes a
`Table` of it. `sql(name = table) { }` runs SQL over
tables and gives a table back.

## Async work

```kotlin
val a = async { run { sleep 0.3 }; "one" }
val b = async { run { sleep 0.3 }; "two" }
println(awaitAll(a, b))
val squares = (1..5).toList().mapAsync(limit = 2) { n -> run { echo ${n * n} }.toInt() }
println(squares)
try {
  withTimeout(0.2) { run { sleep 5 } }
} catch (e: Timeout) {
  println("timed out")
}
val j = run { sh -c "sleep 0.1; echo done" }.capture().start()
println(j.isDone())
j.wait()
println(j.text())
```

```text
[one, two]
[1, 4, 9, 16, 25]
timed out
false
done
```

Script code stays on one thread. `async { }` starts a task that runs until it waits on a command, an HTTP transfer
or a timer; commands and transfers run at the same time. The two `sleep 0.3` above overlap, and the whole script
takes about 0.6 s. `scope { }` makes a group that fails fast; `withTimeout(s)` cancels what is inside it.

## Tasks

A script can be a build file. Tasks run after the script's body: the ones named on the command line, else
`default`. Save this as `build.dsh` in an empty directory; the first command below makes its one input.

```kotlin
task("build", inputs = ["src/*.c"], outputs = ["app.txt"], desc = "build the app") {
  println("building")
  run { cat src/main.c > app.txt }
}
task("default", deps = ["build"], desc = "build everything") { println("done") }
test("app exists") { assert(File("app.txt").exists(), "no app.txt") }
```

```console
$ mkdir src && printf 'int main(void) { return 0; }\n' > src/main.c
$ dialectsh build.dsh
building
done
$ dialectsh build.dsh
build: up to date
done
$ dialectsh build.dsh test
ok app exists
ok: 1 tests, 0 failed
$ dialectsh build.dsh --help
build  build the app
default  build everything
test:app exists  a test
test  run the tests
```

A task with inputs and outputs is skipped when every output is at least as new as every input, as in make. `deps` only set
the order. Makefile rules join the same graph through a `make { }` block, so a task can depend on a make target:

```kotlin
make {
  greeting.txt: name.txt
  	echo "hello, $$(cat name.txt)" > greeting.txt
}
task("default", deps = ["greeting.txt"]) { println(File("greeting.txt").readText().trim()) }
```

```console
$ echo ada > name.txt
$ dialectsh greet.dsh
echo "hello, $(cat name.txt)" > greeting.txt
hello, ada
$ dialectsh greet.dsh
hello, ada
```

Recipe lines start with a tab, as in any Makefile.

## If you know sh

| sh | dialectsh script |
| --- | --- |
| `x=$(cmd)` | `val x = run { cmd }` |
| `"$x"` to stop splitting | `$x`: a value is always one argument (a list is one per element) |
| `rm $files` with nothing in it | refused; `rm ${files?}` if nothing is fine |
| `set -e` | a failed command raises by default. Use `.status()` to ask for the exit status. |
| `if grep -q x f; then` | `if (run { grep -q x f }.status() == 0)` |
| `grep` that may find nothing | `run { grep x f }.allow([grep: 1]).lines()` |
| `for f in *.c` | `for (f in glob("*.c"))` |
| `export X=1` | `env.X = "1"` |
| `echo … >&2` | `eprintln(…)` |
| `trap 'rm -rf $tmp' EXIT` | `onExit { run { rm -rf $tmp } }` |
| `"$x"` with `x` unset | an error naming the hole; write `${x ?: ""}` when nothing is meant |
| a here-document, `cat > f <<EOF` | `run { cat > f }.input("""…""" + "\n")` or `File(f).writeText(…)`, or a fenced `sh {{ … }}` block |

## If you know Kotlin

| Kotlin | dialectsh script |
| --- | --- |
| `listOf(1, 2)`, `mapOf("a" to 1)` | `[1, 2]`, `[a: 1]`; `listOf` and `to` are errors that say so |
| `7 / 2` is `3`; `0.1 + 0.2` is `0.30000000000000004` | `3.5` and `0.3`, exact; `7 div 2` is `3` |
| `a / n * n == a` tests that `n` divides `a` | `a % n == 0`: `/` is exact, so for Ints and fractions `a / n * n` is `a` whenever `n` is not 0 and the quotient fits (a Double rounds: `1.toDouble() / 49 * 49` is `0.9999999999999999`) |
| `when (a / b) { 3 -> … }` on the truncated quotient | `when (a div b) { 3 -> … }`: `when (7 / 2)` meets `3.5` and takes `else` |
| `Int` has 32 bits and wraps on overflow | one `Int` of 64 bits; overflow is an error |
| `Pair`, `Set`, `Char` | none: two-element lists, `distinct()`, one-character strings |
| classes, interfaces, generics | data classes only |
| `throw Exception("x")` | `throw "x"` or any other value, including `null` |
| `m.groupValues[1]` on a regex match | `m.groups[1]` |
| `m.groups["year"]?.value` for a named group | `m.named.year` |
| `sortedWith(compareBy({ it.a }, { it.b }))` | `sortedBy { [it.a, it.b] }` |
| `"a\nb\n".lines()` is `[a, b, ""]` | `[a, b]`: the last line end ends a line, as a command's output does |

## What dialectsh script refuses

Each script below stops with the message shown. Messages with a code in brackets (such as `D22`) come before the script runs; the code identifies the check that fired, for
searching and for reporting. They give the file, line and column, then the line with a caret under the column:

```text
s.dsh:1:9: unknown name 'nosuch' [D5]
  1 | println(nosuch)
    |         ^
```

The others happen at run time, give the file and line, and can be caught.

| Script | Message |
| --- | --- |
| `val y = 1 + "x"` | `'+' cannot join an integer and a string; to join in this order write x.toString() + s or "$x$s"` |
| `val s = "10"; println(s + 5)` | `'+' joins the text "10" with 5, giving "105"; for the sum, if it fits, write s.toInt() + n; to join write "$s$n" or s + n.toString()` |
| `val m = [size: 3]; m.size` | `'size' is both a key of this map and its count: write m["size"] for the key, m.entries.size for the count` |
| `[1].size()` | `a list has no method 'size'; it is a property: write .size [D22]` |
| `run { rm $files }` with `files` empty | `argument 1 of rm is an empty list; for 'maybe nothing' write ${x?}` |
| `p.x = 2` for `data class P(val x)` | `P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …)` |
| `fun f() { 1 + 1 }` | `the value of this line is lost: a function with { } gives a value only by return; write 'return …', or 'fun f(…) = …' [D23]` |
| `run { sleep ${1 / 2} }` | `0.5 has a fraction part, so it is not a command argument (…): for a decimal write x.toDouble() (sleep ${d.toDouble()}) or "%.2f".format(x); for an integer a.floorDiv(b) or x.roundToInt()` |
| `xs.take(xs.size / 2)` | `a quotient as the count or index of take: '/' is exact, so this works only when the division comes out whole (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt() [D34]` |
| `xs.map { run { wc -l $it } }` | `this lambda's value is used, but it ends in run { }, which runs the command and gives null; write run { … }.ok() for a test, .text() for the output, .status() for the exit status [D29]` |
| `(run { echo hi })` | `parentheses do not capture a command's output: write run { … }.text() for the output, or drop the parentheses to run it [D29]` |
| `f(1)` for `fun f(a, b)` | `no argument for 'b': fun f(a, b) [D8]` |
| `println(nosuch)` | `unknown name 'nosuch' [D5]` |
| `val n: Int = "abc"` | `val n is declared Int, but its value is a String [D33]` |
| `5 // 2` | `'//' starts a comment in dialectsh script, so this line would end before it; for integer division write a div b (…) [D2]` |
| `if (m.b)` with no key `b` | `a condition needs a Boolean, not null; write x == true, x ?: false, or x != null` |
| `run { printf "%s\n" x }` | `'\' before 'n'; write \\ for a backslash or use single quotes: printf '…\n' passes \n to printf as typed (…) [E15]` |

## What 0.1 does not have

- **Imports.** A script is one file; there is no way yet to share code between scripts.
- **Classes other than data classes,** interfaces, generics, sets, pairs and a character type.
- **Stability.** The library, the numeric types and parts of the syntax will change in 0.2.
- **Speed in tight loops.** Script code runs as Lua with checks on every operation. It is meant for glue, not for
  computation.
- **A sandbox.** A script can do whatever its user can.
- **GNU utilities.** The commands in `run { }` are dialectsh's own versions unless another program of that name comes first on `PATH` (a full path names that file), and their
  output differs from GNU's in places (see [Commands](#commands)).

## Where to go next

- The architecture behind it: [architecture.md](architecture.md).
- The library goes further than this tour: compression (zstd, gzip), an HTTP client (`http.get(url)`), hashing and
  random numbers, `math`, an option parser (`cli(args) { … }`), YAML, TOML, INI and XML documents with a query
  language (`sel { }`), CSV (`text.parseCsv()`, `xs.toCsv()`), and times as numbers of seconds (`now()`, and methods such as
  `t.utcText()` and `text.toEpoch()`). [library.md](library.md) lists what is there.
- `dialectsh --check file.dsh` compiles a script without running it and prints the errors it finds, stage by stage:
  a syntax error is reported alone, and the unknown names and other compile-time errors in the rest of the script
  appear only after it is fixed. Errors that happen only when the script runs are not found.

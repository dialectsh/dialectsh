# SPDX-License-Identifier: MIT
# habits from bash and Kotlin that real scripts bring: each one either works or
# stops with a message that names the dialectsh script form

# sh's command lookup is which(1) here
t run-command-v "s:1:7: 'command' is not a command here; to find a program write run { which NAME }.text() for its path, or run { which NAME"\
" >/dev/null }.ok() to test for it [E19]/2" <<'E'
run { command -v git }
E
t run-type-word "type hash/0" <<'E'
run { echo type hash }
E
# a builtin reached through a value is refused when it runs, naming sh { }
t run-builtin-value "s:2: umask: is a sh builtin, not a program, so run { } cannot start it; for sh's own commands write a sh { } block/127" <<'E'
val c = "umask"
run { $c }
E
# cd and pwd act on the shell: the hint names the dialectsh script way, not a run { cd } that E19 refuses
t habit-cd "s:1:1: unknown name 'cd'; a script does not change its working directory: give a command block its own, run { … }.cwd(dir), and"\
" join paths with File(dir) / name [D5]/2" <<'E'
cd /tmp
E
t habit-pwd "s:1:9: unknown name 'pwd'; the working directory is File(\".\").absolute(), or run { pwd }.text() [D5]/2" <<'E'
val d = pwd()
E
t habit-read "s:1:1: dialectsh script has no 'read': read standard input with stdin.readLine() (null at its end), or for (line in stdin)"\
" [D12]/2" <<'E'
read line
E
t habit-source "s:1:1: dialectsh script has no 'source': a script is one file in this version; for sh code write a sh { } block [D12]/2" <<'E'
source lib.sh
E
t habit-shift "s:1:1: unknown name 'shift'; the arguments are the list args: args.drop(1) is the rest [D5]/2" <<'E'
shift
val x = 1
E
# Kotlin and Groovy names without a method here: the message names the dialectsh script form
t habit-totable "s:2: a list has no method 'toTable'; dialectsh script says Table.of(xs) for a list of maps (sql { … }.toTable() for a"\
" query's rows)/1" <<'E'
val rows = sql { select 1 as n }
rows.toTable().print()
E
t habit-tablesof "1/0" <<'E'
val rows = sql { select 1 as n }
println(Table.of(rows).size)
E
t habit-intersect "s:1:16: a list has no method 'intersect'; dialectsh script says filter { it in other }.distinct() (there are no sets)"\
" [D22]/2" <<'E'
println([1, 2].intersect([2]))
E
t habit-toboolean "s:1:16: a string has no method 'toBoolean'; dialectsh script says s == \"true\" (or s.lowercase() == \"true\") [D22]/2" <<'E'
println("true".toBoolean())
E
t habit-trimmargin-hint "[1, 2]/0" <<'E'
println("  |1\n  |2".lines().map { it.trimStart().removePrefix("|") })
E
# Kotlin's list minus operator: the method is there
t habit-list-minus "s:1: '-' needs numbers, not a list; for the list without some elements write xs.minus(x) (a list: each of them)/1" <<'E'
println([1, 2, 3] - [2])
E
t habit-list-minus-right "s:1: '-' needs numbers, not a list/1" <<'E'
println(1 - [2])
E
t habit-list-minus-method "[1, 3]/0" <<'E'
println([1, 2, 3].minus([2]))
E
# Kotlin's += on a val holding a mutable list: the hint names add
t habit-val-plusassign "s:2:1: 'xs' is a val; only a var can be assigned: declare it var xs to change it; to change the list or map it holds"\
" write xs.add(x), xs.addAll(ys) or xs[k] = v [D4]/2" <<'E'
val xs = [1]
xs += 2
E
t habit-val-count "s:2:1: 'n' is a val; only a var can be assigned: declare it var n to change it [D4]/2" <<'E'
val n = 1
n += 1
E
# Kotlin's trim(vararg chars): one-character strings; text is refused, naming removePrefix
t trim-chars "a-b x-_ €x [] a/0" <<'E'
println("--a-b--".trim("-"), "_-x-_".trimStart("-", "_"), "€x€€".trimEnd("€"), "--".trim("-").toList(), "ééaé".trim("é"))
E
t trim-text "s:1: trim takes characters, each a one-character string (trim(\"-\", \"_\")), not the text \"ab\"; for a prefix or suffix"\
" write removePrefix(s), removeSuffix(s)/1" <<'E'
println("a".trim("ab"))
E
t trim-blank "x/0" <<'E'
println(" \tx\n".trim())
E
# Kotlin's split(sep, limit = n): the option names the limit; limit = 1 is D30 as split(sep, 1) is
t split-limit-option "[a, b=c] [a, b2c] [x, y, z]/0" <<'E'
println("a=b=c".split("=", limit = 2), "a1b2c".split(re { \d }, limit = 2), "x:y:z".split(":", limit = 0))
E
t split-limit-one "s:1:15: split(sep, 1) is the whole string (a limit counts pieces, as in Kotlin); to split once write split(sep, 2) [D30]/2" <<'E'
println("a=b".split("=", limit = 1))
E
t split-option-unknown "s:1:26: split has no option 'max'; its options are limit [D8]/2" <<'E'
println("a=b".split("=", max = 2))
E
# Kotlin collection names that had no form here: lastOrNull, mapKeys, putAll
t list-lastornull "3 null 2 null/0" <<'E'
println([1, 2, 3].lastOrNull(), [].lastOrNull(), [1, 2, 3].lastOrNull { it < 3 }, [1].lastOrNull { it > 5 })
E
t map-mapkeys-putall "[A: 1, B: 2] [a1: 1, b2: 2] [a: 9, b: 2, c: 3]/0" <<'E'
val m = [a: 1, b: 2]
val up = m.mapKeys { it.key.uppercase() }
val joined = m.mapKeys { k, v -> "$k$v" }
m.putAll([c: 3, a: 9])
println(up, joined, m)
E
t map-putall-list "s:1: putAll takes a map, not a list/1" <<'E'
[a: 1].putAll([1])
E
# do-while names the loop that replaces it; Kotlin's ?: run { } names the dialectsh script forms
t habit-do-while "s:2:1: 'do' is not in this version: for a loop that runs at least once write while (true) { …; if (!(cond)) break } [D2]/2" <<'E'
var j = 3
do { j -= 1 } while (j > 0)
E
t habit-elvis-throw "s:1: PORT is not a number/1" <<'E'
val port = "x".toIntOrNull() ?: throw "PORT is not a number"
E
# awk(text) { }: an argument is a file; text with a line end names .input
t awk-text-arg "s:1: awk: an argument of awk(…) is a file to read, and this one holds a line end; to give text as the input write"\
" awk { … }.input(text)/1" <<'E'
println(awk("a 1\nb 2") { { s += $2 } END { print s } })
E
t awk-text-input "3/0" <<'E'
println(awk { { s += $2 } END { print s } }.input("a 1\nb 2\n").text())
E
# a task script with a top-level cli(args): --help shows the options, then the tasks; --tasks still lists them
cat > help.dsh <<'E'
val o = cli(args) {
  --release: bool "optimised build"
}
task("build", desc = "compile") { println("build ${o.release}") }
task("default", deps = ["build"])
E
t task-cli-help "Usage: s.dsh [options] [TASK...]  Options:       --release  optimised build   -h, --help     show this help and exit  Tasks:"\
"   build  compile   default/0" --help < help.dsh
t task-cli-tasks "build  compile default/0" --tasks < help.dsh
t task-cli-run "build true/0" --release build < help.dsh
# spec/16 §6.8 writes prependIndent(indent = "    "), Kotlin's parameter name
t prependindent-option "> a > b/0" <<'E'
println("a\nb".prependIndent(indent = "> "))
E
# sh's $1 inside double quotes of run { } (text for sh -c): single quotes or \$1
t run-dquote-positional "s:1:19: '\$1' in double quotes: run { } has no positional parameters; for text that sh -c reads put it in single"\
" quotes ('… \$1 …') or write \\\$1; the script's arguments are args [E16]/2" <<'E'
run { sh -c "echo $1" _ x }
E
t run-squote-positional "x/0" <<'E'
run { sh -c 'echo $1' _ x }
E

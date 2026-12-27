# SPDX-License-Identifier: MIT
set -eu
dsh=$(realpath "${1:-build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
export LC_ALL=C.UTF-8 TZ=UTC
run() {
    "$dsh" --dialect sh -c 'awk "$@"' sh "$@"
}

run '@load "ordchr"
@load "time"
@load "intdiv"
BEGIN {
    f = "ord"
    if (@f(chr(233)) != 233 || chr(ord("界")) != "界") exit 1
    if (!("chr" in FUNCTAB) || "stat" in FUNCTAB) exit 2
    if (strptime("2000-01-01", "%Y-%m-%d") != 946684800) exit 3
    if (sleep(0) || gettimeofday() < 1) exit 4
    if (intdiv(-7, 3, a) || a["quotient"] != -2 || a["remainder"] != -1) exit 5
}'
run 'BEGIN { if ("chr" in FUNCTAB) exit 1 }'
if run '@load "no_such_module"
BEGIN {print 1}' 2>/dev/null; then exit 1; fi
echo 'ok awk built-in extension registration and calls'

mkdir -p a/b
printf 'one\ntwo\n' >a/b/file
ln -s .. a/b/up
touch empty
run '@load "filefuncs"
@load "readfile"
BEGIN {
    paths[1] = "a"
    if (fts(paths, FTS_PHYSICAL, tree)) exit 1
    if (tree["a"]["b"]["file"]["stat"]["size"] != 8) exit 2
    if (tree["a"]["b"]["up"]["stat"]["linkval"] != "..") exit 3
    if (statvfs(".", fs) || fs["bsize"] <= 0) exit 4
    if (chdir("a/b") || stat("up", st) || st["type"] != "symlink") exit 5
    if (stat("up", st, 1) || st["type"] != "directory") exit 6
    if (stat("missing", st) != -1 || length(st) || !ERRNO) exit 7
    if (readfile("file") != "one\ntwo\n") exit 8
}'
out=$(run '@load "readfile"
BEGIN { PROCINFO["readfile"] = 1 }
{ print FNR, length($0) }' a/b/file empty)
test "$out" = '1 8
1 0'
echo 'ok awk metadata, tree walk and whole-file records'

out=$(run 'BEGIN {
    for (i = 0; i < 4; i++) {
        switch (i - 1) {
        case -1: continue
        case 0:
        case 1: print i
                break
        default:
            switch ("hello") {
            case /ell/: print "match"
            case "unused": print "fallthrough"
            }
        }
    }
    switch (++calls) { default: print "unexpected"; case 1: print calls }
}')
test "$out" = '1
2
match
fallthrough
1'
echo 'ok awk switch fallthrough, break and continue'

run '@load "fnmatch"
BEGIN {
    if (fnmatch("*.c", "dir/main.c", FNM["PATHNAME"]) != FNM_NOMATCH) exit 1
    if (fnmatch("*.c", "dir/main.c", 0)) exit 2
    if (fnmatch("*", ".hidden", FNM["PERIOD"]) != FNM_NOMATCH) exit 3
}'
out=$(run '@load "readdir"
BEGIN { FS = "/" }
$2 == "file" { print $3 }
$2 == "up" { print $3 }
FILENAME == "a" { nextfile }
ENDFILE { if (FNR < 1) exit 1 }' a a/b | sort)
test "$out" = 'f
l'
echo 'ok awk filename matching and directory input'

"$dsh" --applet awk 'BEGIN { print PROCINFO["pid"], PROCINFO["ppid"] }' >ids &
child=$!
wait "$child"
test "$(cat ids)" = "$child $$"
echo 'ok awk process identity'

run '@load "filefuncs"
BEGIN {
    paths[1] = "a"
    if (fts(paths, FTS_PHYSICAL, tree)) exit 1
    paths[1] = "empty"
    if (fts(paths, FTS_PHYSICAL, tree) || !("a" in tree) || !("empty" in tree)) exit 2
    if (fts(paths, FTS_LOGICAL + FTS_PHYSICAL, tree) != -1 || !ERRNO) exit 3
    if (fts(paths, FTS_PHYSICAL, paths) || !(1 in paths) || !("empty" in paths)) exit 4
}'
echo text | run '@load "readfile"
BEGIN { PROCINFO["readfile"] = 1 }
END { if (NR || !ERRNO || !PROCINFO["errno"]) exit 1 }'
echo 'ok awk cumulative tree walks and whole-file input errors'

# Comments after an operator or a for separator continue the expression.
test "$(run 'BEGIN {
    for (; # no condition
         ;) {
        print 1 ? # true
            "yes" : # false
            "no"
        break
    }
}')" = yes

# Format without executing actions. Delimiters in strings, comments and
# regexps are data. A second formatting pass must be stable.
src='BEGIN{print "{;}";for(i=0;i<2;i++){if ("}" ~ /[}]/) print i}} # }'
test -z "$(run --pretty-print=pretty.awk "$src")"
grep -Fx 'BEGIN {' pretty.awk
grep -Fx "$(printf '\t\t')if (\"}\" ~ /[}]/) print i" pretty.awk
grep -F '# }' pretty.awk
test "$(run -f pretty.awk)" = "$(run "$src")"
run -o -f pretty.awk
cmp pretty.awk awkprof.out
run -o- -f pretty.awk >second
cmp pretty.awk second
if run -oexisting 'BEGIN {' 2>/dev/null; then exit 1; fi
test ! -e existing
if run -o. 'BEGIN {}' 2>/dev/null; then exit 1; fi
echo 'ok awk pretty printing and continuations'

# In a directory that was removed a shell keeps the PWD it was given: awk's commands and sh -c.
mkdir gone
out=$(cd gone && rmdir ../gone && PWD=$dir/gone "$dsh" --dialect sh -c '
awk "BEGIN { system(\"echo \$PWD; env | grep ^PWD=\") }"
sh -c "echo \$PWD; env | grep ^PWD="')
test "$out" = "$dir/gone
PWD=$dir/gone
$dir/gone
PWD=$dir/gone"
echo 'ok awk PWD of a command in a removed directory'

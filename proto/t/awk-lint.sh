# SPDX-License-Identifier: MIT
# Runtime warnings use the active setting and preserve ordinary I/O.
set -eu
dsh=$(realpath "${1:-build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"

cat >settings.awk <<'AWK'
BEGIN {
    split("0 0x", mode)
    LINT = mode[1]
    delete entries["quiet"]
    LINT = mode[2]
    entries["present"] = 1
    delete entries["present"]
    delete entries["missing"]
    value = int("0")
    LINT = 0
    delete entries["quiet"]
    print value, length(entries)
}
AWK
"$dsh" --dialect sh -c 'awk -f settings.awk' >out 2>err
test "$(cat out)" = "0 0"
cat >expected <<'WARN'
awk: settings.awk:8: warning: delete: index `missing' not in array `entries'
awk: settings.awk:9: warning: int: received non-numeric argument
awk: settings.awk:10: warning: turning off `--lint' due to assignment to `LINT'
WARN
diff -u expected err

cat >streams.awk <<'AWK'
BEGIN {
    print "one" >> "record"
    print "two" > "record"
    fflush("record")
    getline line < "record"
    print line, close("record"), close("record"), close("rec" "ord")
    print unused, unused
}
AWK
"$dsh" --dialect sh -c 'awk -v LINT=1 -f streams.awk' >out 2>err
test "$(head -1 out)" = "one 0 0 -1"
cat >expected <<'WARN'
awk: streams.awk:3: warning: unnecessary mixing of `>' and `>>' for file `record'
awk: streams.awk:5: warning: `record' used for input file and for output file
awk: streams.awk:6: warning: close: `record' is not an open file, pipe or co-process
awk: streams.awk:7: warning: reference to uninitialized variable `unused'
WARN
diff -u expected err

echo 'BEGIN { LINT = "fatal"; delete a[1]; print "late" }' >fatal.awk
rc=0
"$dsh" --dialect sh -c 'awk -f fatal.awk' >out 2>err || rc=$?
test "$rc" = 2
test ! -s out
grep -F 'fatal: delete: index' err >/dev/null
echo 'ok awk runtime lint'

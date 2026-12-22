# SPDX-License-Identifier: MIT
# Nested array keys, parameter forwarding and subarray lifetimes.
set -eu
dsh=${1:-build/dsh}
run_awk() {
    "$dsh" --dialect sh -c 'awk "$1"' dsh "$1"
}

actual=$(run_awk '
function read_scalar(x) { return x }
function row(x, y) {
    x["x", "y"] = 4
    y["x", "y"] += 5
    print x["x", "y"], length(y)
}
function forward(z) { row(z, z) }
function detach(parent, child, key) {
    delete parent
    if (length(child))
        exit 1
    child["name"] = "value"
    for (key in child)
        print key, child[key]
}
BEGIN {
    untouched[1]
    read_scalar(untouched[2])
    if (typeof(untouched[1]) != "unassigned" || typeof(untouched[2]) != "unassigned")
        exit 1
    if (length(a[1]))
        exit 1
    print typeof(a[1])
    forward(a[1])
    print isarray(a[1]), (("x", "y") in a[1])
    delete a[1]["x", "y"]
    print length(a[1]), length(a)
    delete a[99][++n]
    print n, length(a)
    a[1]["name"] = "value"
    detach(a, a[1])
    print length(a)
    split("four three", a[2], " ")
    asort(a, sorted)
    sorted[1][1] = "changed"
    print sorted[1][1], a[2][1], a[2][2]
    for (i in a[2]) {
        delete a[2]
        total += i
    }
    print total, length(a)
    split("+nan 2 -1 +inf", vals, " ")
    asort(vals, nums, "@val_num_asc")
    if (nums[1] != -1 || nums[2] != 2 || nums[3] "" != "+inf" || nums[4] "" != "+nan")
        exit 1
}')
expected='untyped
9 1
1 1
0 1
1 1
name value
0
changed four three
3 0'
if [ "$actual" != "$expected" ]; then
    printf 'unexpected nested array output\n%s\n' "$actual" >&2
    exit 1
fi

for invalid in \
    'BEGIN { a[1] = 9; a[1][2] = 3 }' \
    'BEGIN { a[1][2] = 5; a[1] = 6 }' \
    'BEGIN { a[1][2] = 5; a[1] = a[1] }' \
    'function f(x) { x[2] = 4 } BEGIN { f(23) }' \
    'function f(x) { x[2] = 4; x } BEGIN { f() }' \
    'function f(x) { x[1] = x } BEGIN { f(a) }' \
    'BEGIN { SYMTAB["missing"]["key"] = 1 }' \
    'function f(x, y) { y[1] = x } BEGIN { f(a, a) }' \
    'function f(x) { a; x[1] = 4 } BEGIN { f(a) }' \
    'function f(x) { x = 1 } BEGIN { f(a); a[1] = 4 }' \
    'function f(x) { delete x } BEGIN { f(FUNCTAB) }' \
    'BEGIN { FUNCTAB["length"] = 1 }' \
    'BEGIN { SYMTAB["missing"] = 1 }' \
    'BEGIN { a[1][] = 3 }'
do
    status=0
    run_awk "$invalid" >/dev/null 2>&1 || status=$?
    if [ "$status" != 2 ]; then
        printf 'expected awk error, got status %s for %s\n' "$status" "$invalid" >&2
        exit 1
    fi
done

run_awk '
function preserve(x) { return x }
BEGIN {
    a[1] = preserve(mkbool("0"))
    a[2] = mkbool(0)
    a[3] = 4
    asort(a, sorted, "@val_type_asc")
    if (typeof(sorted[1]) != "number|bool" || sorted[1] != 0 || sorted[2] != 1)
        exit 1
    sorted[2]++
    if (typeof(sorted[2]) != "number")
        exit 1

    f = "split"
    for (i = 1; i <= 2; i++)
        if (@f("x:y", entries, ":", gaps) != 2 || entries[2] != "y" || gaps[1] != ":")
            exit 1
    f = "match"
    if (@f("abc", "(b)", captures) != 2 || captures[1] != "b")
        exit 1
    f = "gsub"
    $0 = "ababa"
    if (@f("a", "y") != 3 || $0 != "ybyby")
        exit 1
    f = "dcngettext"
    if (@f("one", "many", 3) != "many")
        exit 1
}'

run_awk '
BEGIN {
    if (typeof(items) != "untyped" || isarray(items))
        exit 1
    items[1] = 3
    if (!isarray(items) || !("test" in FUNCTAB) || !("length" in FUNCTAB))
        exit 1
    name = FUNCTAB["test"]
    if (@name() != 5)
        exit 1
    x = 3
    SYMTAB["x"]++
    if (x != 4 || "test" in SYMTAB || "isarray" in SYMTAB)
        exit 1
    count = asorti(SYMTAB, names)
    for (i = 1; i <= count; i++)
        if (names[i] == "items")
            found++
    if (found != 1 || SYMTAB["PREC"] != 53 || SYMTAB["TEXTDOMAIN"] != "messages")
        exit 1
    if (!asort(FUNCTAB, sorted) || !("test" in FUNCTAB))
        exit 1
}
function test() { return 5 }'

# Identifiers describe the compiled program, before BEGIN changes types.
run_awk '
function plusone(localarg) { return localarg + 1 }
BEGIN {
    rows[1] = 3
    if (PROCINFO["identifiers"]["rows"] != "untyped" ||
        PROCINFO["identifiers"]["plusone"] != "user" ||
        PROCINFO["identifiers"]["split"] != "builtin" ||
        PROCINFO["identifiers"]["ARGV"] != "array" ||
        "localarg" in PROCINFO["identifiers"])
        exit 1
}'

# Reject invalid declarations before running any BEGIN actions.
for invalid in \
    'function bad(x) { x() } function x() { print "global" }' \
    'function bad(x, y, x) { return x }' \
    'function bad(FS) { return FS }' \
    'function bad(x) { bad = x }'
do
    status=0
    out=$(run_awk "BEGIN { print 1 } $invalid" 2>/dev/null) || status=$?
    test "$status" = 1 && test -z "$out" || exit 1
done

run_awk '
BEGIN {
    a[0] = 0
    split("0 1", input)
    if (typeof(0) != "number" || typeof(a[0]) != "number" || typeof(input[1]) != "strnum")
        exit 1
}'

echo 'ok awk nested arrays'
